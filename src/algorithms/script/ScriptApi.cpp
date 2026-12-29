// ScriptApi.cpp —— 脚本 API 实现层
// 为 Lua 脚本提供与系统交互的接口，包括算法调用、连接读写、相机采集、结果存取和日志记录等功能
#include "plugin_api/TempImageCache.h"
#include "ScriptApi.h"
#include "algorithms/VisionTools.h"
#include "algorithms/script/AlgorithmScriptEngine.h"
#include "diagnostics/TessdataResolver.h"
#include "execution/ExecutionController.h"
#include "logging/Logger.h"
#include "motion/MotionManager.h"
#include <QCoreApplication>
#include <QBuffer>
#include <QEventLoop>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QJsonValue>
#include <QMetaObject>
#include <QDebug>
#include <QThread>
#include <QDateTime>
#include <QImage>
#include <QPainter>
#include <QPen>
#include <QFont>
#include <QColor>
#include <QDir>
#include <QJSValue>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QtMath>
#include <QQueue>
#include <QPointF>
#include <QRect>
#include <QRegularExpression>
#include <QSslError>
#include <QTimer>
#include <QUrl>
#include <QVector>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <exception>

#ifdef MACHINEVISION_WITH_ZXING
#include "Barcode.h"
#include "BarcodeFormat.h"
#include "ImageView.h"
#include "ReadBarcode.h"
#include "ReaderOptions.h"
#endif

#ifdef MACHINEVISION_WITH_TESSERACT
#include <tesseract/baseapi.h>
#include <tesseract/resultiterator.h>
#endif

namespace {
template<typename ReturnArg, typename... Args>
bool invokeBlocking(QObject *object, const char *member,
                    ReturnArg result, Args... args)
{
    if (!object)
        return false;
    const Qt::ConnectionType connection =
        object->thread() == QThread::currentThread()
        ? Qt::DirectConnection : Qt::BlockingQueuedConnection;
    return QMetaObject::invokeMethod(object, member, connection, result, args...);
}

template<typename... Args>
bool invokeBlockingVoid(QObject *object, const char *member, Args... args)
{
    if (!object)
        return false;
    const Qt::ConnectionType connection =
        object->thread() == QThread::currentThread()
        ? Qt::DirectConnection : Qt::BlockingQueuedConnection;
    return QMetaObject::invokeMethod(object, member, connection, args...);
}

template<typename... Args>
bool invokeQueued(QObject *object, const char *member, Args... args)
{
    if (!object)
        return false;
    const Qt::ConnectionType connection =
        object->thread() == QThread::currentThread()
        ? Qt::DirectConnection : Qt::QueuedConnection;
    return QMetaObject::invokeMethod(object, member, connection, args...);
}

QVariant invokeProperty(QObject *object, const char *name)
{
    if (!object)
        return {};
    if (object->thread() == QThread::currentThread())
        return object->property(name);

    QVariant value;
    QMetaObject::invokeMethod(object, [object, name, &value]() {
        value = object->property(name);
    }, Qt::BlockingQueuedConnection);
    return value;
}

QString normalizedOperationMode(const QString &mode)
{
    const QString normalized = mode.trimmed().toLower();
    if (normalized == QStringLiteral("debug")
            || normalized == QStringLiteral("sample")
            || normalized == QStringLiteral("simulation")) {
        return QStringLiteral("debug");
    }
    if (normalized == QStringLiteral("dryrun")
            || normalized == QStringLiteral("dry-run")) {
        return QStringLiteral("dryRun");
    }
    return QStringLiteral("production");
}

QImage imageFromJsValue(const QJSValue &value, QString *error)
{
    if (!value.isObject()) {
        if (error) *error = QStringLiteral("图像参数不是对象");
        return {};
    }
    const int width = value.property(QStringLiteral("width")).toInt();
    const int height = value.property(QStringLiteral("height")).toInt();
    constexpr qint64 kMaxPixels = 64LL * 1024 * 1024;
    const qint64 pixels = qint64(width) * qint64(height);
    if (width <= 0 || height <= 0 || pixels > kMaxPixels) {
        if (error) *error = QStringLiteral("图像尺寸无效或过大");
        return {};
    }
    const qint64 byteCount = pixels * 4;
    const QJSValue data = value.property(QStringLiteral("data"));
    QImage image(width, height, QImage::Format_RGBA8888);
    if (image.isNull()) {
        if (error) *error = QStringLiteral("图像分配失败");
        return {};
    }
    const QJSValue buffer = data.property(QStringLiteral("buffer"));
    const QByteArray raw = buffer.isObject()
            ? buffer.toVariant().toByteArray() : QByteArray();
    if (raw.size() == byteCount) {
        std::memcpy(image.bits(), raw.constData(), size_t(byteCount));
    } else {
        if (qint64(data.property(QStringLiteral("length")).toInt()) != byteCount) {
            if (error) *error = QStringLiteral("像素数据尺寸不匹配");
            return {};
        }
        for (qint64 i = 0; i < byteCount; ++i)
            image.bits()[i] = static_cast<uchar>(data.property(static_cast<quint32>(i)).toInt());
    }
    return image;
}

QImage imageFromVariant(const QVariant &value, QString *error)
{
    if (value.metaType().id() == qMetaTypeId<QImage>())
        return value.value<QImage>();
    if (value.metaType().id() == qMetaTypeId<QJSValue>())
        return imageFromJsValue(value.value<QJSValue>(), error);

    const QVariantMap map = value.toMap();
    if (map.isEmpty()) {
        if (error) *error = QStringLiteral("图像参数不是对象");
        return {};
    }

    const int width = map.value(QStringLiteral("width")).toInt();
    const int height = map.value(QStringLiteral("height")).toInt();
    constexpr qint64 kMaxPixels = 64LL * 1024 * 1024;
    const qint64 pixels = qint64(width) * qint64(height);
    if (width <= 0 || height <= 0 || pixels > kMaxPixels) {
        if (error) *error = QStringLiteral("图像尺寸无效或过大");
        return {};
    }
    const qint64 byteCount = pixels * 4;
    QImage image(width, height, QImage::Format_RGBA8888);
    if (image.isNull()) {
        if (error) *error = QStringLiteral("图像分配失败");
        return {};
    }

    const QVariant data = map.value(QStringLiteral("data"));
    if (data.metaType().id() == qMetaTypeId<QByteArray>()) {
        const QByteArray raw = data.toByteArray();
        if (raw.size() != byteCount) {
            if (error) *error = QStringLiteral("像素数据尺寸不匹配");
            return {};
        }
        std::memcpy(image.bits(), raw.constData(), size_t(byteCount));
        return image;
    }

    if (data.metaType().id() == qMetaTypeId<QJSValue>()) {
        const QJSValue typed = data.value<QJSValue>();
        const QJSValue buffer = typed.property(QStringLiteral("buffer"));
        const QByteArray raw = buffer.isObject()
                ? buffer.toVariant().toByteArray() : QByteArray();
        if (raw.size() == byteCount) {
            std::memcpy(image.bits(), raw.constData(), size_t(byteCount));
            return image;
        }
        if (typed.property(QStringLiteral("length")).toInt() == byteCount) {
            for (qint64 i = 0; i < byteCount; ++i)
                image.bits()[i] = static_cast<uchar>(
                    typed.property(static_cast<quint32>(i)).toInt());
            return image;
        }
    }

    const QVariantList bytes = data.toList();
    if (bytes.size() == byteCount) {
        for (qint64 i = 0; i < byteCount; ++i)
            image.bits()[i] = static_cast<uchar>(bytes.at(i).toInt());
        return image;
    }

    if (error) *error = QStringLiteral("像素数据尺寸不匹配");
    return {};
}

QRect roiRect(const QVariantMap &roi, const QSize &size, QString *error)
{
    const int x = qRound(roi.value(QStringLiteral("x"), 0).toDouble());
    const int y = qRound(roi.value(QStringLiteral("y"), 0).toDouble());
    const int width = qRound(roi.value(QStringLiteral("width"), 0).toDouble());
    const int height = qRound(roi.value(QStringLiteral("height"), 0).toDouble());
    QRect rect(x, y, width, height);
    rect = rect.intersected(QRect(QPoint(0, 0), size));
    if (rect.width() <= 0 || rect.height() <= 0) {
        if (error) *error = QStringLiteral("ROI 超出图像范围");
        return {};
    }
    return rect;
}

int grayAt(const QImage &image, int x, int y)
{
    if (x < 0 || y < 0 || x >= image.width() || y >= image.height())
        return 0;
    return qGray(image.pixel(x, y));
}

QVariantMap visionError(const QString &error)
{
    return {{QStringLiteral("ok"), false}, {QStringLiteral("error"), error}};
}

QString templateDirectory()
{
    QString base = qEnvironmentVariable("MACHINEVISION_BASE_DIR").trimmed();
    if (base.isEmpty())
        base = QDir::cleanPath(QCoreApplication::applicationDirPath()
                               + QStringLiteral("/../../.."));
    return QDir(base).absoluteFilePath(QStringLiteral("Templates"));
}

QString templatePath(const QString &name)
{
    QString safe = name.trimmed();
    safe.replace(QRegularExpression(QStringLiteral("[^A-Za-z0-9_-]")),
                 QStringLiteral("_"));
    if (safe.isEmpty())
        safe = QStringLiteral("template");
    return templateDirectory() + QLatin1Char('/') + safe + QStringLiteral(".png");
}

QImage templateImageFromValue(const QJSValue &value, QString *error)
{
    if (value.isString()) {
        const QImage image(templatePath(value.toString()));
        if (image.isNull() && error)
            *error = QStringLiteral("模板文件不存在或无法读取");
        return image;
    }
    return imageFromJsValue(value, error);
}

// 字符串按本地图片路径读取，对象按脚本图像对象解析（黄金图对比用）
QImage imageFromPathOrValue(const QJSValue &value, QString *error)
{
    if (value.isString()) {
        const QString path = value.toString();
        const QImage image(path);
        if (image.isNull() && error)
            *error = QStringLiteral("无法读取图片：") + path;
        return image;
    }
    return imageFromJsValue(value, error);
}

// QImage → 脚本图像对象 {width,height,data(Uint8Array RGBA8888)}
QVariantMap jsImageMap(const QImage &image, AlgorithmScriptEngine *engine)
{
    const QImage rgba = image.convertToFormat(QImage::Format_RGBA8888);
    const QByteArray bytes(reinterpret_cast<const char *>(rgba.constBits()),
                           rgba.sizeInBytes());
    QJSValue typed = engine ? engine->newUint8Array(bytes) : QJSValue();
    return {{QStringLiteral("width"), rgba.width()},
            {QStringLiteral("height"), rgba.height()},
            {QStringLiteral("data"), QVariant::fromValue(typed)}};
}

// 对 ROI 内的二值图做 4 邻域连通域分析（binary 索引为 ROI 局部坐标）
QVariantMap analyzeBinaryBlobs(const QRect &rect, const QVector<bool> &binary,
                               int minArea, int maxArea)
{
    const int w = rect.width();
    const int h = rect.height();
    QVector<bool> visited(w * h, false);
    QVariantList blobs;
    const int dx[4] = {1, -1, 0, 0};
    const int dy[4] = {0, 0, 1, -1};
    for (int i = 0; i < binary.size(); ++i) {
        if (!binary[i] || visited[i])
            continue;
        QQueue<int> queue;
        queue.enqueue(i);
        visited[i] = true;
        int area = 0;
        int minX = w, minY = h, maxX = 0, maxY = 0;
        double sumX = 0.0, sumY = 0.0;
        while (!queue.isEmpty()) {
            const int current = queue.dequeue();
            const int x = current % w;
            const int y = current / w;
            ++area; minX = qMin(minX, x); minY = qMin(minY, y);
            maxX = qMax(maxX, x); maxY = qMax(maxY, y);
            sumX += x; sumY += y;
            for (int n = 0; n < 4; ++n) {
                const int nx = x + dx[n], ny = y + dy[n];
                if (nx < 0 || ny < 0 || nx >= w || ny >= h)
                    continue;
                const int next = ny * w + nx;
                if (binary[next] && !visited[next]) {
                    visited[next] = true;
                    queue.enqueue(next);
                }
            }
        }
        if (area < minArea || (maxArea > 0 && area > maxArea))
            continue;
        blobs.append(QVariantMap{
            {QStringLiteral("x"), rect.left() + minX},
            {QStringLiteral("y"), rect.top() + minY},
            {QStringLiteral("width"), maxX - minX + 1},
            {QStringLiteral("height"), maxY - minY + 1},
            {QStringLiteral("cx"), rect.left() + sumX / area},
            {QStringLiteral("cy"), rect.top() + sumY / area},
            {QStringLiteral("area"), area}
        });
    }
    std::sort(blobs.begin(), blobs.end(), [](const QVariant &a, const QVariant &b) {
        return a.toMap().value(QStringLiteral("area")).toInt()
                > b.toMap().value(QStringLiteral("area")).toInt();
    });
    return {{QStringLiteral("ok"), true}, {QStringLiteral("blobs"), blobs},
            {QStringLiteral("count"), blobs.size()}};
}
}

ScriptApi::ScriptApi(QObject *parent)
    : QObject(parent)
{
    // 构造函数：初始化 QObject 基类
}

ScriptApi::~ScriptApi() = default;

void ScriptApi::setConnectionMgr(QObject *mgr)
{
    if (m_offlineMode)
        return;
    // 设置连接管理器，用于后续查找和管理 Modbus、串口连接
    m_connMgr = mgr;
}

void ScriptApi::setCameraManager(QObject *mgr)
{
    if (m_offlineMode)
        return;
    m_cameraMgr = mgr;
}

void ScriptApi::setAlgorithmManager(QObject *mgr)
{
    // 设置算法管理器，用于后续查找和管理各种图像处理算法
    m_algoMgr = mgr;
}

void ScriptApi::setLogger(Logger *logger)
{
    // 设置日志记录器，用于将脚本日志输出到系统日志
    m_logger = logger;
}

void ScriptApi::setLogPrefix(const QString &prefix)
{
    // 设置日志前缀，用于区分不同脚本引擎的日志输出
    m_logPrefix = prefix;
}

void ScriptApi::setEngine(AlgorithmScriptEngine *engine)
{
    // 设置关联的脚本引擎，用于结果图像显示和判据设置
    m_engine = engine;
}

void ScriptApi::setExecutionController(ExecutionController *controller)
{
    if (m_offlineMode)
        return;
    m_executionController = controller;
}

void ScriptApi::setProductionStore(QObject *store)
{
    if (m_offlineMode)
        return;
    m_productionStore = store;
}

void ScriptApi::setInspectionResultStore(QObject *store)
{
    if (m_offlineMode)
        return;
    m_inspectionResultStore = store;
}

void ScriptApi::setStateMachineRunner(QObject *runner)
{
    if (m_offlineMode)
        return;
    m_stateMachineRunner = runner;
}

void ScriptApi::setDryRun(bool dryRun)
{
    m_dryRun = dryRun;
}

void ScriptApi::setOperationMode(const QString &mode)
{
    m_operationMode = normalizedOperationMode(mode);
}

QString ScriptApi::effectiveOperationMode() const
{
    if (m_dryRun)
        return QStringLiteral("dryRun");
    if (m_offlineMode)
        return QStringLiteral("offline");
    return m_operationMode;
}

void ScriptApi::setOfflineMode(bool offlineMode)
{
    if (m_offlineMode == offlineMode)
        return;
    m_offlineMode = offlineMode;
    if (!m_offlineMode)
        return;

    // 即使调用方误把在线依赖注入到离线引擎，离线策略也必须在 API 层拒绝副作用。
    // 仅保留算法、标定查询和日志；全局变量由 AlgorithmScriptEngine 清空。
    m_connMgr = nullptr;
    m_cameraMgr = nullptr;
    m_executionController = nullptr;
    m_productionStore = nullptr;
    m_motionManager = nullptr;
    m_stateMachineRunner = nullptr;
    m_inspectionResultStore = nullptr;
    m_dryRun = false;
}

QVariantMap ScriptApi::offlineGuardReport() const
{
    QVariantMap latest;
    if (!m_offlineBlockedOperations.isEmpty())
        latest = m_offlineBlockedOperations.constLast().toMap();
    return {
        {QStringLiteral("enabled"), m_offlineMode},
        {QStringLiteral("blockedCount"), m_offlineBlockedOperations.size()},
        {QStringLiteral("permittedCount"), m_offlinePermittedCount},
        {QStringLiteral("blockedOperations"), m_offlineBlockedOperations},
        {QStringLiteral("latestBlocked"), latest},
        {QStringLiteral("latestReason"),
         latest.value(QStringLiteral("reason")).toString()}
    };
}

QVariantMap ScriptApi::offlineBlockedResult(const QString &operation)
{
    if (m_offlineMode)
        rejectOffline(operation);
    return offlineRejection(operation);
}

void ScriptApi::clearOfflineGuardReport()
{
    m_offlineBlockedOperations.clear();
    m_offlinePermittedCount = 0;
}

bool ScriptApi::rejectOffline(const QString &operation)
{
    if (!m_offlineMode)
        return false;
    const QString reason = QStringLiteral("离线复测已阻止设备/生产操作：%1").arg(operation);
    m_offlineBlockedOperations.append(QVariantMap{
        {QStringLiteral("operation"), operation},
        {QStringLiteral("reason"), reason},
        {QStringLiteral("at"), QDateTime::currentDateTimeUtc().toString(Qt::ISODate)},
        {QStringLiteral("blocked"), true}
    });
    while (m_offlineBlockedOperations.size() > 128)
        m_offlineBlockedOperations.removeFirst();
    log(QStringLiteral("离线复测阻止: ") + operation);
    return true;
}

QVariantMap ScriptApi::offlineRejection(const QString &operation) const
{
    return {
        {QStringLiteral("ok"), false},
        {QStringLiteral("blocked"), true},
        {QStringLiteral("offlineBlocked"), true},
        {QStringLiteral("operation"), operation},
        {QStringLiteral("error"),
         QStringLiteral("离线复测禁止设备或生产操作：%1").arg(operation)}
    };
}

void ScriptApi::noteOfflinePermitted(const QString &operation) const
{
    if (m_offlineMode)
        ++m_offlinePermittedCount;
}

bool ScriptApi::sendText(const QString &connName, const QString &text)
{
    if (rejectOffline(QStringLiteral("sendText(%1)").arg(connName)))
        return false;
    QObject *conn = findConnection(connName);
    if (!conn) {
        log(QStringLiteral("错误: 连接 '%1' 不存在").arg(connName));
        return false;
    }
    bool accepted = false;
    if (conn->metaObject()->indexOfMethod("sendText(QString)") >= 0) {
        invokeBlocking(conn, "sendText", Q_RETURN_ARG(bool, accepted),
                       Q_ARG(QString, text));
    } else if (conn->metaObject()->indexOfMethod("write(QString)") >= 0) {
        int written = -1;
        invokeBlocking(conn, "write", Q_RETURN_ARG(int, written),
                       Q_ARG(QString, text));
        accepted = written >= 0;
    } else {
        log(QStringLiteral("错误: 连接 '%1' 不支持文本发送").arg(connName));
        return false;
    }
    return accepted;
}

QString ScriptApi::receiveText(const QString &connName)
{
    if (rejectOffline(QStringLiteral("receiveText(%1)").arg(connName)))
        return {};
    QObject *conn = findConnection(connName);
    if (!conn) {
        log(QStringLiteral("错误: 连接 '%1' 不存在").arg(connName));
        return {};
    }
    if (conn->metaObject()->indexOfMethod("readBuffer()") >= 0) {
        QString text;
        invokeBlocking(conn, "readBuffer", Q_RETURN_ARG(QString, text));
        return text;
    }

    const QVariant buffer = invokeProperty(conn, "receiveBuffer");
    if (buffer.isValid()) {
        const QString text = buffer.toString();
        invokeBlockingVoid(conn, "clearBuffer");
        return text;
    }
    return {};
}

QVariantMap ScriptApi::httpRequest(const QString &connName, const QString &method,
                                   const QString &path, const QString &body,
                                   int timeoutMs, const QVariantMap &headers)
{
    if (rejectOffline(QStringLiteral("httpRequest(%1 %2)")
                              .arg(method, path)))
        return offlineRejection(QStringLiteral("httpRequest"));
    if (QThread::currentThread() == qApp->thread()) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"),
                 QStringLiteral("HTTP 请求必须在脚本工作线程执行")}};
    }

    QObject *connection = findConnection(connName);
    if (!connection) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("连接不存在: %1").arg(connName)}};
    }

    const QString baseUrl = invokeProperty(connection, "baseUrl").toString();
    QString urlText = path;
    if (!path.startsWith(QStringLiteral("http://"))
        && !path.startsWith(QStringLiteral("https://"))) {
        QString base = baseUrl;
        if (!base.endsWith(QLatin1Char('/')) && !path.startsWith(QLatin1Char('/')))
            base += QLatin1Char('/');
        urlText = base + path;
    }
    const QUrl url(urlText);
    if (!url.isValid() || url.scheme().isEmpty()) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("HTTP 地址无效: %1").arg(urlText)}};
    }

    const QString normalizedMethod = method.trimmed().toUpper();
    if (normalizedMethod != QStringLiteral("GET")
        && normalizedMethod != QStringLiteral("POST")
        && normalizedMethod != QStringLiteral("PUT")) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("不支持的 HTTP 方法: %1").arg(method)}};
    }
    if (cancellationRequested()) {
        return {{QStringLiteral("ok"), false}, {QStringLiteral("status"), 0},
                {QStringLiteral("body"), QString()},
                {QStringLiteral("error"), QStringLiteral("操作已取消")}};
    }

    const int connectionTimeout = invokeProperty(connection, "timeoutMs").toInt();
    const int waitMs = timeoutMs > 0 ? timeoutMs
                                    : (connectionTimeout > 0 ? connectionTimeout : 5000);
    QString sslError;
    QNetworkAccessManager network;
    QNetworkRequest request(url);
    request.setHeader(QNetworkRequest::ContentTypeHeader,
                      QStringLiteral("application/json"));
    for (auto it = headers.cbegin(); it != headers.cend(); ++it) {
        if (!it.key().trimmed().isEmpty())
            request.setRawHeader(it.key().toUtf8(), it.value().toString().toUtf8());
    }
    request.setTransferTimeout(waitMs);

    QObject::connect(&network, &QNetworkAccessManager::sslErrors, &network,
                     [&sslError](QNetworkReply *, const QList<QSslError> &errors) {
        QStringList messages;
        for (const QSslError &error : errors)
            messages << error.errorString();
        sslError = QStringLiteral("SSL 错误：%1").arg(messages.join(QStringLiteral("; ")));
    });

    QNetworkReply *reply = nullptr;
    if (normalizedMethod == QStringLiteral("GET"))
        reply = network.get(request);
    else if (normalizedMethod == QStringLiteral("PUT"))
        reply = network.put(request, body.toUtf8());
    else
        reply = network.post(request, body.toUtf8());
    if (!reply) {
        return {{QStringLiteral("ok"), false}, {QStringLiteral("status"), 0},
                {QStringLiteral("body"), QString()},
                {QStringLiteral("error"), QStringLiteral("无法创建 HTTP 请求")}};
    }

    QEventLoop loop;
    QTimer timer;
    timer.setSingleShot(true);
    QTimer cancelTimer;
    cancelTimer.setInterval(25);
    bool timedOut = false;
    bool cancelled = false;
    QObject::connect(&timer, &QTimer::timeout, &loop, [&]() {
        timedOut = true;
        reply->abort();
        loop.quit();
    });
    QObject::connect(&cancelTimer, &QTimer::timeout, &loop, [&]() {
        if (!cancellationRequested())
            return;
        cancelled = true;
        reply->abort();
        loop.quit();
    });
    QObject::connect(reply, &QNetworkReply::finished, &loop, &QEventLoop::quit);
    timer.start(waitMs);
    cancelTimer.start();
    loop.exec(QEventLoop::ExcludeUserInputEvents);
    timer.stop();
    cancelTimer.stop();

    const QNetworkReply::NetworkError networkError = reply->error();
    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    QString error;
    if (cancelled || cancellationRequested())
        error = QStringLiteral("操作已取消");
    else if (timedOut)
        error = QStringLiteral("HTTP 请求超时");
    else if (!sslError.isEmpty())
        error = sslError;
    else if (networkError != QNetworkReply::NoError)
        error = reply->errorString();
    const QString responseBody = QString::fromUtf8(reply->readAll());
    reply->deleteLater();

    const bool ok = error.isEmpty() && status >= 200 && status < 300;
    return {{QStringLiteral("ok"), ok},
            {QStringLiteral("status"), status},
            {QStringLiteral("body"), responseBody},
            {QStringLiteral("error"), error}};
}

QVariantMap ScriptApi::httpGet(const QString &connName, const QString &path,
                               int timeoutMs)
{
    return httpRequest(connName, QStringLiteral("GET"), path, {}, timeoutMs, {});
}

QVariantMap ScriptApi::httpPostJson(const QString &connName, const QString &path,
                                    const QString &jsonBody, int timeoutMs,
                                    const QVariantMap &headers)
{
    return httpRequest(connName, QStringLiteral("POST"), path, jsonBody,
                       timeoutMs, headers);
}

QVariantMap ScriptApi::aiInfer(const QString &connName, const QJSValue &imageValue,
                               const QVariantMap &options)
{
    if (rejectOffline(QStringLiteral("aiInfer(%1)").arg(connName)))
        return offlineRejection(QStringLiteral("aiInfer"));
    if (m_dryRun) {
        return {{QStringLiteral("ok"), true},
                {QStringLiteral("dryRun"), true},
                {QStringLiteral("skipped"), true},
                {QStringLiteral("result"), QVariantMap{}},
                {QStringLiteral("raw"), QString()}};
    }
    if (QThread::currentThread() == qApp->thread()) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"),
                 QStringLiteral("AI 推理请求必须在脚本工作线程执行")}};
    }

    // 1) 图像编码为 base64（推理在外部服务，本软件只负责传输）
    const QString format = options.value(QStringLiteral("format"),
                                         QStringLiteral("jpeg")).toString();
    const int quality = options.value(QStringLiteral("quality"), 90).toInt();
    const QVariantMap encoded = imageToBase64(imageValue, format, quality);
    if (!encoded.value(QStringLiteral("ok")).toBool())
        return encoded;

    // 2) 组装请求体：{ imageField: base64, format, ...payload }
    const QString imageField = options.value(QStringLiteral("imageField"),
                                             QStringLiteral("image")).toString();
    QJsonObject body;
    body.insert(imageField, encoded.value(QStringLiteral("base64")).toString());
    body.insert(QStringLiteral("format"),
                encoded.value(QStringLiteral("format")).toString());
    const QVariantMap payload = options.value(QStringLiteral("payload")).toMap();
    for (auto it = payload.cbegin(); it != payload.cend(); ++it)
        body.insert(it.key(), QJsonValue::fromVariant(it.value()));

    // 3) 通过既有 HTTP 连接发送（工作线程内等待，不阻塞 UI）
    const QString path = options.value(QStringLiteral("path"),
                                       QStringLiteral("/predict")).toString();
    const int timeoutMs = options.value(QStringLiteral("timeoutMs"), -1).toInt();
    const QVariantMap headers = options.value(QStringLiteral("headers")).toMap();
    const QString jsonBody = QString::fromUtf8(
        QJsonDocument(body).toJson(QJsonDocument::Compact));
    QVariantMap response = httpRequest(connName, QStringLiteral("POST"), path,
                                       jsonBody, timeoutMs, headers);

    // 4) 解析服务端 JSON 结果；非 JSON 时 result 为空、raw 保留原文
    const QString raw = response.value(QStringLiteral("body")).toString();
    QJsonParseError parseError{};
    const QJsonDocument doc = QJsonDocument::fromJson(raw.toUtf8(), &parseError);
    QVariantMap result;
    if (parseError.error == QJsonParseError::NoError && doc.isObject())
        result = doc.object().toVariantMap();
    response.insert(QStringLiteral("result"), result);
    response.insert(QStringLiteral("raw"), raw);
    return response;
}

void ScriptApi::addInspectionItem(const QString &name, const QVariant &value,
                                  const QString &unit, bool ok)
{
    if (rejectOffline(QStringLiteral("addInspectionItem(%1)").arg(name)))
        return;
    if (!m_inspectionResultStore) {
        log(QStringLiteral("错误: 检测结果存储未连接，addInspectionItem 被忽略"));
        return;
    }
    invokeQueued(m_inspectionResultStore, "addItem", Q_ARG(QString, name),
                 Q_ARG(QVariant, value), Q_ARG(QString, unit), Q_ARG(bool, ok));
}

void ScriptApi::clearInspectionItems()
{
    if (rejectOffline(QStringLiteral("clearInspectionItems")))
        return;
    if (!m_inspectionResultStore)
        return;
    invokeQueued(m_inspectionResultStore, "clear");
}

QVariant ScriptApi::readNode(const QString &connName, const QString &nodeId)
{
    if (rejectOffline(QStringLiteral("readNode(%1)").arg(connName)))
        return {};
    QObject *conn = findConnection(connName);
    if (!conn || conn->metaObject()->indexOfMethod("readNodeSync(QString,int)") < 0) {
        log(QStringLiteral("错误: 连接 '%1' 不是 OPC UA 连接").arg(connName));
        return {};
    }
    QVariant result;
    invokeBlocking(conn, "readNodeSync", Q_RETURN_ARG(QVariant, result),
                   Q_ARG(QString, nodeId), Q_ARG(int, 5000));
    return result;
}

bool ScriptApi::writeNode(const QString &connName, const QString &nodeId,
                          const QVariant &value)
{
    if (rejectOffline(QStringLiteral("writeNode(%1)").arg(connName)))
        return false;
    QObject *conn = findConnection(connName);
    if (!conn || conn->metaObject()->indexOfMethod("writeNodeSync(QString,QVariant,int)") < 0) {
        log(QStringLiteral("错误: 连接 '%1' 不是 OPC UA 连接").arg(connName));
        return false;
    }
    bool ok = false;
    invokeBlocking(conn, "writeNodeSync", Q_RETURN_ARG(bool, ok),
                   Q_ARG(QString, nodeId), Q_ARG(QVariant, value), Q_ARG(int, 5000));
    return ok;
}

QVariant ScriptApi::plcReadTag(const QString &connName, const QString &tagName,
                               const QString &dataType)
{
    if (rejectOffline(QStringLiteral("plcReadTag(%1)").arg(connName)))
        return {};
    QObject *conn = findConnection(connName);
    if (!conn || conn->metaObject()->indexOfMethod("readTagSync(QString,QString,int)") < 0) {
        log(QStringLiteral("错误: 连接 '%1' 不是 EtherNet/IP 连接").arg(connName));
        return {};
    }
    QVariant result;
    invokeBlocking(conn, "readTagSync", Q_RETURN_ARG(QVariant, result),
                   Q_ARG(QString, tagName), Q_ARG(QString, dataType), Q_ARG(int, 5000));
    return result;
}

bool ScriptApi::plcWriteTag(const QString &connName, const QString &tagName,
                            const QVariant &value)
{
    if (rejectOffline(QStringLiteral("plcWriteTag(%1)").arg(connName)))
        return false;
    QObject *conn = findConnection(connName);
    if (!conn || conn->metaObject()->indexOfMethod("writeTagSync(QString,QVariant,int)") < 0) {
        log(QStringLiteral("错误: 连接 '%1' 不是 EtherNet/IP 连接").arg(connName));
        return false;
    }
    bool ok = false;
    invokeBlocking(conn, "writeTagSync", Q_RETURN_ARG(bool, ok),
                   Q_ARG(QString, tagName), Q_ARG(QVariant, value), Q_ARG(int, 5000));
    return ok;
}

bool ScriptApi::mqttPublish(const QString &connName, const QString &topic,
                            const QString &payload)
{
    if (rejectOffline(QStringLiteral("mqttPublish(%1)").arg(connName)))
        return false;
    QObject *conn = findConnection(connName);
    if (!conn || conn->metaObject()->indexOfMethod("publish(QString,QString)") < 0) {
        log(QStringLiteral("错误: 连接 '%1' 不是 MQTT 连接").arg(connName));
        return false;
    }
    bool ok = false;
    invokeBlocking(conn, "publish", Q_RETURN_ARG(bool, ok),
                   Q_ARG(QString, topic), Q_ARG(QString, payload));
    return ok;
}

bool ScriptApi::raiseEvent(const QString &event)
{
    if (rejectOffline(QStringLiteral("raiseEvent(%1)").arg(event)))
        return false;
    if (!m_stateMachineRunner) {
        log(QStringLiteral("错误: 状态机未连接，事件被忽略：") + event);
        return false;
    }
    bool accepted = false;
    invokeBlocking(m_stateMachineRunner, "postEvent", Q_RETURN_ARG(bool, accepted),
                   Q_ARG(QString, event), Q_ARG(QVariantMap, QVariantMap{}));
    return accepted;
}

void ScriptApi::setMotionManager(MotionManager *manager)
{
    if (m_offlineMode)
        return;
    m_motionManager = manager;
}

void ScriptApi::setCalibrationManager(QObject *manager)
{
    m_calibrationManager = manager;
}

// ========== 内部辅助 ==========

QObject* ScriptApi::findConnection(const QString &name) const
{
    // 根据名称通过连接管理器查找对应的连接对象
    // 使用 QMetaObject::invokeMethod 跨线程调用 connection() 方法
    if (!m_connMgr) return nullptr;

    QObject *conn = nullptr;
    invokeBlocking(m_connMgr, "connection", Q_RETURN_ARG(QObject*, conn),
                   Q_ARG(QString, name));
    return conn;
}

QObject* ScriptApi::findCamera(const QString &name) const
{
    if (!m_cameraMgr) return nullptr;

    QObject *camera = nullptr;
    invokeBlocking(m_cameraMgr, "camera", Q_RETURN_ARG(QObject*, camera),
                   Q_ARG(QString, name));
    return camera;
}

QObject* ScriptApi::findCameraWorker(const QString &name) const
{
    if (!m_cameraMgr)
        return nullptr;

    QObject *worker = nullptr;
    invokeBlocking(m_cameraMgr, "cameraWorker", Q_RETURN_ARG(QObject*, worker),
                   Q_ARG(QString, name));
    return worker;
}

QObject* ScriptApi::findAlgorithm(const QString &name) const
{
    // 根据名称通过算法管理器查找对应的算法对象
    // 使用 QMetaObject::invokeMethod 跨线程调用 algorithm() 方法
    if (!m_algoMgr) return nullptr;

    QObject *algo = nullptr;
    invokeBlocking(m_algoMgr, "algorithm", Q_RETURN_ARG(QObject*, algo),
                   Q_ARG(QString, name));
    return algo;
}

bool ScriptApi::beginControlledAction(const QString &actionName)
{
    m_claimedAction.clear();
    if (cancellationRequested())
        return false;
    if (!m_executionController) {
        m_claimedAction = actionName;
        return true;
    }

    if (!waitForExecution()) {
        log(QStringLiteral("执行已停止，动作未执行: ") + actionName);
        return false;
    }
    bool accepted = false;
    invokeBlocking(m_executionController, "beginAction", Q_RETURN_ARG(bool, accepted),
                   Q_ARG(QString, actionName));
    if (!accepted) {
        log(QStringLiteral("执行器拒绝动作: ") + actionName);
        return false;
    }

    m_claimedAction = actionName;
    return true;
}

void ScriptApi::completeControlledAction()
{
    if (m_claimedAction.isEmpty())
        return;
    if (m_executionController && controllerCurrentAction() == m_claimedAction) {
        invokeBlockingVoid(m_executionController, "completeAction");
    }
    m_claimedAction.clear();
}

bool ScriptApi::waitForExecution()
{
    if (m_executionController
            && m_executionController->thread() == QThread::currentThread()) {
        return m_executionController->waitForExecute(-1);
    }
    while (!cancellationRequested()) {
        if (!m_executionController || controllerCanExecute())
            return true;
        if (controllerMode() == ExecutionController::Stopped)
            return false;
        QThread::msleep(5);
    }
    return false;
}

bool ScriptApi::controllerCanExecute() const
{
    bool canExecute = false;
    invokeBlocking(m_executionController, "canExecute",
                   Q_RETURN_ARG(bool, canExecute));
    return canExecute;
}

int ScriptApi::controllerMode() const
{
    int mode = ExecutionController::Stopped;
    invokeBlocking(m_executionController, "modeValue", Q_RETURN_ARG(int, mode));
    return mode;
}

QString ScriptApi::controllerCurrentAction() const
{
    QString action;
    invokeBlocking(m_executionController, "currentAction",
                   Q_RETURN_ARG(QString, action));
    return action;
}

bool ScriptApi::cancellationRequested() const
{
    return m_engine && m_engine->evaluationCancelled();
}

// ========== 核心算法调用 ==========

QVariantMap ScriptApi::callProcess(const QString &algoName,
                                    const QVariantMap &input)
{
    if (m_dryRun) {
        return {{QStringLiteral("ok"), true},
                {QStringLiteral("dryRun"), true},
                {QStringLiteral("skipped"), true},
                {QStringLiteral("algorithm"), algoName}};
    }
    noteOfflinePermitted(QStringLiteral("callProcess(%1)").arg(algoName));
    // 调用指定算法的 process 方法，传入输入参数并返回处理结果
    // 如果算法不存在或调用失败，返回包含错误信息的 QVariantMap
    auto *algo = findAlgorithm(algoName);
    if (!algo) {
        log("错误: 算法 '" + algoName + "' 不存在");
        return {{"ok", false}, {"error", "算法不存在: " + algoName}};
    }

    if (!beginControlledAction(QStringLiteral("algorithm:") + algoName))
        return {{"ok", false}, {"error", "执行已暂停或停止"}};

    QVariantMap effectiveInput = input;
    if (input.contains(QStringLiteral("image"))) {
        QString imageError;
        const QImage image = imageFromVariant(input.value(QStringLiteral("image")),
                                              &imageError);
        if (image.isNull()) {
            completeControlledAction();
            log(QStringLiteral("错误: 算法图像参数无效：") + imageError);
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"), imageError}};
        }
        effectiveInput.insert(QStringLiteral("image"), QVariant::fromValue(image));
    }

    QVariantMap ret;
    const bool ok = invokeBlocking(algo, "process", Q_RETURN_ARG(QVariantMap, ret),
                                   Q_ARG(QVariantMap, effectiveInput));
    completeControlledAction();

    if (!ok) {
        log("错误: 调用 '" + algoName + ".process' 失败");
        return {{"ok", false}, {"error", "process 调用失败"}};
    }

    return ret;
}

QStringList ScriptApi::algorithmNames() const
{
    noteOfflinePermitted(QStringLiteral("algorithmNames"));
    // 获取所有已注册算法的名称列表
    // 通过算法管理器获取所有算法对象，然后逐一查询其名称
    if (!m_algoMgr) return {};

    QVariantList ret;
    invokeBlocking(m_algoMgr, "algorithms", Q_RETURN_ARG(QVariantList, ret));

    QStringList names;
    for (const auto &v : ret) {
        QObject *algo = v.value<QObject *>();
        if (algo) {
            QString n;
            invokeBlocking(algo, "name", Q_RETURN_ARG(QString, n));
            names.append(n);
        }
    }
    return names;
}

QStringList ScriptApi::algorithmTypes() const
{
    noteOfflinePermitted(QStringLiteral("algorithmTypes"));
    // 获取所有已注册算法的类型列表
    if (!m_algoMgr) return {};

    QStringList ret;
    invokeBlocking(m_algoMgr, "algorithmTypes", Q_RETURN_ARG(QStringList, ret));
    return ret;
}

QVariantMap ScriptApi::createAlgorithm(const QString &name, const QString &type,
                                       const QVariantMap &config)
{
    if (rejectOffline(QStringLiteral("createAlgorithm(%1)").arg(name)))
        return offlineRejection(QStringLiteral("createAlgorithm"));
    QObject *created = nullptr;
    const bool invoked = invokeBlocking(m_algoMgr, "createAlgorithm",
                                        Q_RETURN_ARG(QObject *, created),
                                        Q_ARG(QString, name),
                                        Q_ARG(QString, type),
                                        Q_ARG(QVariantMap, config));
    if (!invoked || !created) {
        QString error = invokeProperty(m_algoMgr, "lastError").toString();
        if (error.isEmpty())
            error = QStringLiteral("Algorithm creation failed: %1").arg(type);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), error}};
    }
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("name"), invokeProperty(created, "name").toString()},
            {QStringLiteral("type"),
             invokeProperty(created, "algorithmType").toString()}};
}

bool ScriptApi::removeAlgorithm(const QString &name)
{
    if (rejectOffline(QStringLiteral("removeAlgorithm(%1)").arg(name)))
        return false;
    return invokeBlockingVoid(m_algoMgr, "removeAlgorithm", Q_ARG(QString, name));
}

// ========== 连接查询 ==========

QVariantList ScriptApi::readRegs(const QString &connName, int addr, int count)
{
    if (rejectOffline(QStringLiteral("readRegs(%1)").arg(connName)))
        return {};
    // 从指定连接的起始地址 addr 处读取 count 个寄存器的值
    // 返回寄存器值列表，连接不存在时返回空列表
    auto *conn = findConnection(connName);
    if (!conn) {
        log("错误: 连接 '" + connName + "' 不存在");
        return {};
    }

    if (!beginControlledAction(QStringLiteral("readRegs:") + connName))
        return {};

    QVariant ret;
    invokeBlocking(conn, "readRegisters", Q_RETURN_ARG(QVariant, ret),
                   Q_ARG(int, addr), Q_ARG(int, count));
    completeControlledAction();
    return ret.toList();
}

void ScriptApi::writeReg(const QString &connName, int addr, int value)
{
    // 向指定连接的单个寄存器写入值，内部调用 writeRegs 实现
    writeRegs(connName, addr, {value});
}

void ScriptApi::writeRegs(const QString &connName, int addr,
                           const QVariantList &values)
{
    if (rejectOffline(QStringLiteral("writeRegs(%1)").arg(connName)))
        return;
    // 从指定连接的起始地址 addr 处批量写入多个寄存器的值
    auto *conn = findConnection(connName);
    if (!conn) {
        log("错误: 连接 '" + connName + "' 不存在");
        return;
    }

    if (!beginControlledAction(QStringLiteral("writeRegs:") + connName))
        return;

    invokeBlockingVoid(conn, "writeRegisters", Q_ARG(int, addr),
                       Q_ARG(QVariantList, values));
    completeControlledAction();
}

bool ScriptApi::isConnected(const QString &connName)
{
    if (rejectOffline(QStringLiteral("isConnected(%1)").arg(connName)))
        return false;
    // 检查指定连接是否处于已连接状态
    auto *conn = findConnection(connName);
    if (!conn)
        conn = findCamera(connName);
    if (!conn) return false;

    QVariant ret;
    invokeBlocking(conn, "connected", Q_RETURN_ARG(QVariant, ret));
    return ret.toBool();
}

QString ScriptApi::connStatus(const QString &connName)
{
    if (rejectOffline(QStringLiteral("connStatus(%1)").arg(connName)))
        return QStringLiteral("离线复测不可用");
    // 获取指定连接的状态文本描述
    auto *conn = findConnection(connName);
    if (!conn)
        conn = findCamera(connName);
    if (!conn) return "不存在";

    QVariant ret;
    invokeBlocking(conn, "statusText", Q_RETURN_ARG(QVariant, ret));
    return ret.toString();
}

QStringList ScriptApi::connectionNames() const
{
    if (const_cast<ScriptApi *>(this)->rejectOffline(QStringLiteral("connectionNames")))
        return {};
    // 获取所有连接和相机的名称列表
    QStringList names;

    auto appendNames = [&names](const QVariant &value) {
        for (const auto &item : value.toList()) {
            QObject *object = item.value<QObject *>();
            if (!object)
                continue;
            QString name;
            invokeBlocking(object, "name", Q_RETURN_ARG(QString, name));
            const QString text = name;
            if (!text.isEmpty() && !names.contains(text))
                names.append(text);
        }
    };

    if (m_connMgr) {
        QVariantList connections;
        invokeBlocking(m_connMgr, "connections", Q_RETURN_ARG(QVariantList, connections));
        appendNames(connections);
    }
    if (m_cameraMgr) {
        QVariantList cameras;
        invokeBlocking(m_cameraMgr, "cameras", Q_RETURN_ARG(QVariantList, cameras));
        appendNames(cameras);
    }
    return names;
}

// ========== 结果存取 ==========

void ScriptApi::setResult(const QString &key, const QVariant &value)
{
    noteOfflinePermitted(QStringLiteral("setResult(%1)").arg(key));
    // 以键值对的形式存储脚本执行结果，供后续脚本步骤使用
    m_results[key] = value;
}

QVariant ScriptApi::getResult(const QString &key) const
{
    noteOfflinePermitted(QStringLiteral("getResult(%1)").arg(key));
    // 根据键名获取之前存储的脚本执行结果
    return m_results.value(key);
}

void ScriptApi::clearResults()
{
    noteOfflinePermitted(QStringLiteral("clearResults"));
    // 清空所有已存储的结果数据
    m_results.clear();
}

// ========== 相机 / 图像 ==========

QVariantMap ScriptApi::capture(const QString &cameraName)
{
    if (rejectOffline(QStringLiteral("capture(%1)").arg(cameraName)))
        return offlineRejection(QStringLiteral("capture"));
    return captureInternal(cameraName, {});
}

QVariantMap ScriptApi::captureWithParams(const QString &cameraName,
                                         const QVariantMap &parameters)
{
    if (rejectOffline(QStringLiteral("captureWithParams(%1)").arg(cameraName)))
        return offlineRejection(QStringLiteral("captureWithParams"));
    return captureInternal(cameraName, parameters);
}

QVariantMap ScriptApi::dryRunImage() const
{
    const QByteArray pixels(4, static_cast<char>(0xff));
    QVariantMap result{
        {QStringLiteral("ok"), true},
        {QStringLiteral("dryRun"), true},
        {QStringLiteral("skipped"), true},
        {QStringLiteral("imageOrigin"), QStringLiteral("dryRun")},
        {QStringLiteral("operationMode"), effectiveOperationMode()},
        {QStringLiteral("width"), 1},
        {QStringLiteral("height"), 1},
        {QStringLiteral("imagePath"), QString()}
    };
    if (m_engine)
        result.insert(QStringLiteral("data"),
                      QVariant::fromValue(m_engine->newUint8Array(pixels)));
    return result;
}

QVariantMap ScriptApi::captureFailure(const QString &cameraName,
                                      const QString &error) const
{
    return {
        {QStringLiteral("ok"), false},
        {QStringLiteral("error"), error.isEmpty()
                 ? QStringLiteral("相机采集失败") : error},
        {QStringLiteral("camera"), cameraName},
        {QStringLiteral("imageOrigin"), QStringLiteral("device")},
        {QStringLiteral("operationMode"), effectiveOperationMode()}
    };
}

QVariantMap ScriptApi::captureInternal(const QString &cameraName,
                                       const QVariantMap &parameters)
{
    if (m_dryRun)
        return dryRunImage();
    const bool debugFallback =
            effectiveOperationMode() == QStringLiteral("debug");
    // 从指定相机采集图像，返回包含宽度、高度和像素数据的 QVariantMap
    // 图像格式转换为 RGBA8888，像素数据以 QVariantList 形式返回
    QObject *cameraWorker = findCameraWorker(cameraName);
    QObject *camera = findCamera(cameraName);
    if (!cameraWorker && !camera) {
        log(debugFallback
            ? QStringLiteral("调试模式：相机 '%1' 不存在，交由脚本决定是否回退样图")
                  .arg(cameraName)
            : QStringLiteral("错误: 相机 '%1' 不存在").arg(cameraName));
        return captureFailure(cameraName,
                              QStringLiteral("相机 '%1' 不存在").arg(cameraName));
    }

    const QString connectionType = camera
        ? invokeProperty(camera, "connectionType").toString()
        : QStringLiteral("camera");
    if (connectionType != QStringLiteral("camera")) {
        log("错误: '" + cameraName + "' 不是相机连接");
        return captureFailure(cameraName,
                              QStringLiteral("'%1' 不是相机连接").arg(cameraName));
    }

    if (!beginControlledAction(QStringLiteral("capture:") + cameraName)) {
        return captureFailure(cameraName,
                              QStringLiteral("执行器未就绪或采集动作已取消"));
    }

    if (!parameters.isEmpty()) {
        QVariantMap applied;
        bool invoked = false;
        if (m_cameraMgr) {
            // Route through the manager so validation, desired configuration
            // and schema revisions stay consistent with the camera page.
            invoked = invokeBlocking(m_cameraMgr,
                                     "applyCameraParametersForCapture",
                                     Q_RETURN_ARG(QVariantMap, applied),
                                     Q_ARG(QString, cameraName),
                                     Q_ARG(QVariantMap, parameters));
        } else if (cameraWorker) {
            invoked = invokeBlocking(cameraWorker, "applyParametersBlocking",
                                     Q_RETURN_ARG(QVariantMap, applied),
                                     Q_ARG(QVariantMap, parameters));
        } else if (camera) {
            invoked = invokeBlocking(camera, "applyParameters",
                                     Q_RETURN_ARG(QVariantMap, applied),
                                     Q_ARG(QVariantMap, parameters));
        }
        if (!invoked || !applied.value(QStringLiteral("ok"), true).toBool()) {
            completeControlledAction();
            const QString error = applied.value(QStringLiteral("error")).toString();
            const QString message = error.isEmpty() ? cameraName : error;
            log(QStringLiteral("相机参数应用失败: ") + message);
            return captureFailure(cameraName,
                                  QStringLiteral("相机参数应用失败：%1").arg(message));
        }
    }

    QVariant imgVar;
    QString imagePath;
    QString captureError;
    QVariantMap workerResult;
    if (cameraWorker) {
        const bool invoked = invokeBlocking(
            cameraWorker, "captureBlocking",
            Q_RETURN_ARG(QVariantMap, workerResult));
        imgVar = workerResult.value(QStringLiteral("image"));
        imagePath = workerResult.value(QStringLiteral("imagePath")).toString();
        captureError = workerResult.value(QStringLiteral("error")).toString();
        if (!invoked && captureError.isEmpty())
            captureError = QStringLiteral("相机工作线程未响应");
        if (!captureError.isEmpty())
            log(QStringLiteral("相机采集失败: ") + captureError);
    } else if (camera) {
        const bool invoked = invokeBlocking(
            camera, "capture", Q_RETURN_ARG(QVariant, imgVar));
        if (!invoked)
            captureError = QStringLiteral("相机未响应采集请求");
        imagePath = invokeProperty(camera, "imagePath").toString();
    } else {
        completeControlledAction();
        return captureFailure(cameraName, QStringLiteral("相机不可用"));
    }
    completeControlledAction();
    QImage img = imgVar.value<QImage>();
    if (img.isNull()) {
        if (captureError.isEmpty())
            captureError = QStringLiteral("从 '%1' 采集图像失败").arg(cameraName);
        log(debugFallback
            ? QStringLiteral("调试模式：%1，交由脚本决定是否回退样图")
                  .arg(captureError)
            : QStringLiteral("错误: ") + captureError);
        return captureFailure(cameraName, captureError);
    }

    img = img.convertToFormat(QImage::Format_RGBA8888);
    int w = img.width();
    int h = img.height();
    const uchar *bits = img.constBits();
    const int byteCount = w * h * 4;

    // 像素数据用 ArrayBuffer 支持的 Uint8Array 返回：避免为每个字节创建
    // QVariant（640×480 一次采集要构造 120 万个 QVariant），脚本仍可 data[i]
    // / data.length 访问，但内存和 CPU 都降一个数量级。
    const QByteArray pixelBytes(reinterpret_cast<const char *>(bits), byteCount);
    QJSValue typedData = m_engine ? m_engine->newUint8Array(pixelBytes) : QJSValue();

    QVariantMap result;
    result["width"] = w;
    result["height"] = h;
    result["data"] = QVariant::fromValue(typedData);
    result["imagePath"] = imagePath;
    result["ok"] = true;
    result["operationMode"] = effectiveOperationMode();
    const QString sourceKind =
            workerResult.value(QStringLiteral("sourceKind")).toString();
    const QString cameraClass = camera
            ? QString::fromLatin1(camera->metaObject()->className()) : QString();
    const bool simulated = sourceKind.compare(QStringLiteral("simulated"),
                                               Qt::CaseInsensitive) == 0
            || cameraClass.contains(QStringLiteral("Simulated"), Qt::CaseInsensitive);
    result["imageOrigin"] = simulated ? QStringLiteral("simulated")
                                      : QStringLiteral("device");
    const QStringList metadataKeys{
        QStringLiteral("attemptId"),
        QStringLiteral("captureSequence"),
        QStringLiteral("triggerSequence"),
        QStringLiteral("frameSequence"),
        QStringLiteral("capturedAtMs"),
        QStringLiteral("captureDurationMs"),
        QStringLiteral("deviceFrameNumber"),
        QStringLiteral("triggerSource"),
        QStringLiteral("sourceKind")
    };
    for (const QString &key : metadataKeys) {
        if (workerResult.contains(key))
            result.insert(key, workerResult.value(key));
    }

    if (m_engine)
        m_engine->setResultImageUrl(imagePath);

    return result;
}

void ScriptApi::showResult(const QJSValue &pixelData)
{
    if (m_dryRun)
        return;
    // 将像素数据渲染为 PNG 图像并显示在结果视图中
    // pixelData 应包含 width、height 和 data（RGBA8888 像素数组）
    if (!m_engine) {
        log("错误: ScriptApi 未绑定引擎");
        return;
    }

    if (!pixelData.isObject()) {
        log("错误: showResult 参数不是图像对象");
        return;
    }

    const int w = pixelData.property("width").toInt();
    const int h = pixelData.property("height").toInt();
    const QJSValue data = pixelData.property("data");
    // 上限避免超大尺寸导致乘法溢出或分配失败：4K RGBA 约 33MB，留足余量
    constexpr qint64 kMaxPixels = 64LL * 1024 * 1024;
    const qint64 pixelCount = qint64(w) * qint64(h);
    if (w <= 0 || h <= 0 || pixelCount > kMaxPixels) {
        log("错误: showResult 图像尺寸无效或过大");
        return;
    }
    const qint64 byteCount = pixelCount * 4;

    QImage img(w, h, QImage::Format_RGBA8888);
    if (img.isNull() || img.bits() == nullptr) {
        log("错误: showResult 图像分配失败");
        return;
    }
    uchar *bits = img.bits();

    // capture() 返回的是 Uint8Array：优先走 buffer 一次性拷贝，避免逐字节
    // 的 JS 属性访问（120 万次 property() 调用）；仅旧式数组走回退循环。
    const QJSValue bufferValue = data.property(QStringLiteral("buffer"));
    const QByteArray rawBytes = bufferValue.isObject()
            ? bufferValue.toVariant().toByteArray() : QByteArray();
    if (rawBytes.size() == byteCount) {
        std::memcpy(bits, rawBytes.constData(), size_t(byteCount));
    } else {
        if (qint64(data.property(QStringLiteral("length")).toInt()) != byteCount) {
            log("错误: showResult 像素数据尺寸不匹配");
            return;
        }
        for (qint64 i = 0; i < byteCount; ++i)
            bits[i] = static_cast<uchar>(data.property(static_cast<quint32>(i)).toInt());
    }

    // 结果图每帧落盘供界面显示；缓存只保留最近 200 张，避免长期运行塞满磁盘
    if (!m_resultCache)
        m_resultCache.reset(new TempImageCache(QStringLiteral("result"), 200,
                                               QStringLiteral("jpg")));
    // 结果图只用于界面展示：超过 1600px 的图先缩放再编码，避免对 4K 原图
    // 做全尺寸 PNG 压缩和 QML 解码（显示窗口通常只有几百像素）
    QImage display = img;
    constexpr int kMaxDisplayDimension = 1600;
    if (display.width() > kMaxDisplayDimension
            || display.height() > kMaxDisplayDimension) {
        display = display.scaled(kMaxDisplayDimension, kMaxDisplayDimension,
                                 Qt::KeepAspectRatio, Qt::SmoothTransformation);
    }
    const QString path = m_resultCache->save(display, nullptr);
    if (path.isEmpty()) {
        log("错误: 结果图像保存失败");
        return;
    }

    m_engine->setResultImageUrl(path);
}

void ScriptApi::setStatus(const QString &message)
{
    noteOfflinePermitted(QStringLiteral("setStatus"));
    if (m_logger)
        invokeQueued(m_logger, "setStatus", Q_ARG(QString, message));
}

void ScriptApi::setVerdict(const QString &v)
{
    noteOfflinePermitted(QStringLiteral("setVerdict(%1)").arg(v));
    // 设置当前脚本执行的判据结果（如 OK / NG）
    if (!m_engine) {
        log("错误: ScriptApi 未绑定引擎");
        return;
    }
    m_engine->setVerdict(v);
}

bool ScriptApi::recordProduction(const QVariantMap &record)
{
    if (rejectOffline(QStringLiteral("recordProduction")))
        return false;
    if (effectiveOperationMode() != QStringLiteral("production")) {
        log(QStringLiteral("调试/空跑结果不写入生产数据（模式：%1）")
            .arg(effectiveOperationMode()));
        return false;
    }
    if (!m_productionStore) {
        log(QStringLiteral("错误: PostgreSQL 生产数据存储未配置"));
        return false;
    }

    bool accepted = false;
    const bool invoked = invokeBlocking(
        m_productionStore, "recordInspection", Q_RETURN_ARG(bool, accepted),
        Q_ARG(QVariantMap, record));
    if (!invoked || !accepted) {
        log(QStringLiteral("警告: 生产数据未写入，PostgreSQL 未启用或当前不可用"));
        return false;
    }
    return true;
}

QVariantMap ScriptApi::homeAll()
{
    if (rejectOffline(QStringLiteral("homeAll")))
        return offlineRejection(QStringLiteral("homeAll"));
    return runMotionAction(QStringLiteral("homeAll"), QVariant(), QStringLiteral("全部轴回零"));
}

QVariantMap ScriptApi::homeAxis(const QString &axisId)
{
    if (rejectOffline(QStringLiteral("homeAxis(%1)").arg(axisId)))
        return offlineRejection(QStringLiteral("homeAxis"));
    return runMotionAction(QStringLiteral("homeAxis"), axisId,
                           QStringLiteral("%1 轴回零").arg(axisId));
}

QVariantMap ScriptApi::moveToPoint(const QString &pointId)
{
    if (rejectOffline(QStringLiteral("moveToPoint(%1)").arg(pointId)))
        return offlineRejection(QStringLiteral("moveToPoint"));
    return runMotionAction(QStringLiteral("movePoint"), pointId,
                           QStringLiteral("移动到点位 %1").arg(pointId));
}

QVariantMap ScriptApi::moveAxes(const QVariantMap &positions)
{
    if (rejectOffline(QStringLiteral("moveAxes")))
        return offlineRejection(QStringLiteral("moveAxes"));
    return runMotionAction(QStringLiteral("moveAxes"), positions,
                           QStringLiteral("多轴定位"));
}

QVariantMap ScriptApi::stopMotion()
{
    if (rejectOffline(QStringLiteral("stopMotion")))
        return offlineRejection(QStringLiteral("stopMotion"));
    if (!m_motionManager)
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("运动管理器未配置")}};
    m_motionManager->requestStopFromAnyThread();
    log(QStringLiteral("已请求停止全部运动轴"));
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("message"), QStringLiteral("已请求停止全部运动轴")}};
}

QVariantMap ScriptApi::motionPositions() const
{
    if (const_cast<ScriptApi *>(this)->rejectOffline(QStringLiteral("motionPositions")))
        return offlineRejection(QStringLiteral("motionPositions"));
    if (!m_motionManager)
        return {};
    return invokeProperty(m_motionManager, "currentPositions").toMap();
}

QVariantMap ScriptApi::roi(double x, double y, double width, double height) const
{
    if (!std::isfinite(x) || !std::isfinite(y)
            || !std::isfinite(width) || !std::isfinite(height)
            || width <= 0.0 || height <= 0.0) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("ROI 参数无效")}};
    }
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("type"), QStringLiteral("roi")},
            {QStringLiteral("x"), x}, {QStringLiteral("y"), y},
            {QStringLiteral("width"), width}, {QStringLiteral("height"), height}};
}

QVariantMap ScriptApi::lineCaliper(double x1, double y1, double x2, double y2,
                                   double width) const
{
    return VisionTools::lineCaliper(x1, y1, x2, y2, width);
}

QVariantMap ScriptApi::circleCaliper(double cx, double cy, double innerRadius,
                                     double outerRadius, double width) const
{
    return VisionTools::circleCaliper(cx, cy, innerRadius, outerRadius, width);
}

QVariantMap ScriptApi::grayStats(const QJSValue &imageValue,
                                 const QVariantMap &roi) const
{
    noteOfflinePermitted(QStringLiteral("grayStats"));
    if (m_dryRun) {
        const QVariantMap skippedRoi{
            {QStringLiteral("x"), 0}, {QStringLiteral("y"), 0},
            {QStringLiteral("width"), 1}, {QStringLiteral("height"), 1}};
        return {{QStringLiteral("ok"), true}, {QStringLiteral("dryRun"), true},
                {QStringLiteral("skipped"), true},
                {QStringLiteral("mean"), 255.0},
                {QStringLiteral("min"), 255}, {QStringLiteral("max"), 255},
                {QStringLiteral("stddev"), 0.0},
                {QStringLiteral("pixelCount"), 1},
                {QStringLiteral("roi"), skippedRoi}};
    }
    QString error;
    const QImage image = imageFromJsValue(imageValue, &error);
    if (image.isNull())
        return visionError(error);
    const QRect rect = roiRect(roi, image.size(), &error);
    if (rect.isEmpty())
        return visionError(error);

    double sum = 0.0;
    double sumSq = 0.0;
    int minValue = 255;
    int maxValue = 0;
    for (int y = rect.top(); y <= rect.bottom(); ++y) {
        for (int x = rect.left(); x <= rect.right(); ++x) {
            const int g = grayAt(image, x, y);
            sum += g; sumSq += g * g;
            minValue = qMin(minValue, g);
            maxValue = qMax(maxValue, g);
        }
    }
    const double count = rect.width() * rect.height();
    const double mean = sum / count;
    const double variance = qMax(0.0, sumSq / count - mean * mean);
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("mean"), mean},
            {QStringLiteral("min"), minValue},
            {QStringLiteral("max"), maxValue},
            {QStringLiteral("stddev"), std::sqrt(variance)},
            {QStringLiteral("pixelCount"), int(count)},
            {QStringLiteral("roi"), QVariantMap{{QStringLiteral("x"), rect.x()},
                                               {QStringLiteral("y"), rect.y()},
                                               {QStringLiteral("width"), rect.width()},
                                               {QStringLiteral("height"), rect.height()}}}};
}

QVariantMap ScriptApi::colorStats(const QJSValue &imageValue,
                                  const QVariantMap &roi) const
{
    noteOfflinePermitted(QStringLiteral("colorStats"));
    if (m_dryRun) {
        const QVariantMap skippedRoi{
            {QStringLiteral("x"), 0}, {QStringLiteral("y"), 0},
            {QStringLiteral("width"), 1}, {QStringLiteral("height"), 1}};
        return {{QStringLiteral("ok"), true}, {QStringLiteral("dryRun"), true},
                {QStringLiteral("skipped"), true},
                {QStringLiteral("meanR"), 255.0}, {QStringLiteral("meanG"), 255.0},
                {QStringLiteral("meanB"), 255.0}, {QStringLiteral("meanGray"), 255.0},
                {QStringLiteral("stddevR"), 0.0}, {QStringLiteral("stddevG"), 0.0},
                {QStringLiteral("stddevB"), 0.0}, {QStringLiteral("stddevGray"), 0.0},
                {QStringLiteral("minR"), 255}, {QStringLiteral("maxR"), 255},
                {QStringLiteral("minG"), 255}, {QStringLiteral("maxG"), 255},
                {QStringLiteral("minB"), 255}, {QStringLiteral("maxB"), 255},
                {QStringLiteral("minGray"), 255}, {QStringLiteral("maxGray"), 255},
                {QStringLiteral("pixelCount"), 1},
                {QStringLiteral("roi"), skippedRoi}};
    }
    QString error;
    const QImage image = imageFromJsValue(imageValue, &error);
    if (image.isNull())
        return visionError(error);
    const QRect rect = roiRect(roi, image.size(), &error);
    if (rect.isEmpty())
        return visionError(error);
    const QImage rgb = image.convertToFormat(QImage::Format_RGB32);
    if (rgb.isNull())
        return visionError(QStringLiteral("图像格式转换失败"));

    double sumR = 0, sumG = 0, sumB = 0, sumGray = 0;
    double sumR2 = 0, sumG2 = 0, sumB2 = 0, sumGray2 = 0;
    int minR = 255, minG = 255, minB = 255, minGray = 255;
    int maxR = 0, maxG = 0, maxB = 0, maxGray = 0;
    for (int y = rect.top(); y <= rect.bottom(); ++y) {
        const QRgb *line = reinterpret_cast<const QRgb *>(rgb.constScanLine(y));
        for (int x = rect.left(); x <= rect.right(); ++x) {
            const int r = qRed(line[x]);
            const int g = qGreen(line[x]);
            const int b = qBlue(line[x]);
            const int gray = qGray(line[x]);
            sumR += r; sumG += g; sumB += b; sumGray += gray;
            sumR2 += double(r) * r; sumG2 += double(g) * g;
            sumB2 += double(b) * b; sumGray2 += double(gray) * gray;
            minR = qMin(minR, r); minG = qMin(minG, g);
            minB = qMin(minB, b); minGray = qMin(minGray, gray);
            maxR = qMax(maxR, r); maxG = qMax(maxG, g);
            maxB = qMax(maxB, b); maxGray = qMax(maxGray, gray);
        }
    }
    const double count = double(rect.width()) * rect.height();
    auto stddev = [count](double sumSq, double sum) {
        const double mean = sum / count;
        return std::sqrt(qMax(0.0, sumSq / count - mean * mean));
    };
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("meanR"), sumR / count},
            {QStringLiteral("meanG"), sumG / count},
            {QStringLiteral("meanB"), sumB / count},
            {QStringLiteral("meanGray"), sumGray / count},
            {QStringLiteral("stddevR"), stddev(sumR2, sumR)},
            {QStringLiteral("stddevG"), stddev(sumG2, sumG)},
            {QStringLiteral("stddevB"), stddev(sumB2, sumB)},
            {QStringLiteral("stddevGray"), stddev(sumGray2, sumGray)},
            {QStringLiteral("minR"), minR}, {QStringLiteral("maxR"), maxR},
            {QStringLiteral("minG"), minG}, {QStringLiteral("maxG"), maxG},
            {QStringLiteral("minB"), minB}, {QStringLiteral("maxB"), maxB},
            {QStringLiteral("minGray"), minGray}, {QStringLiteral("maxGray"), maxGray},
            {QStringLiteral("pixelCount"), int(count)},
            {QStringLiteral("roi"), QVariantMap{{QStringLiteral("x"), rect.x()},
                                                {QStringLiteral("y"), rect.y()},
                                                {QStringLiteral("width"), rect.width()},
                                                {QStringLiteral("height"), rect.height()}}}};
}

QVariantMap ScriptApi::histogram(const QJSValue &imageValue,
                                 const QVariantMap &roi,
                                 const QString &channel) const
{
    noteOfflinePermitted(QStringLiteral("histogram"));
    if (m_dryRun) {
        QVariantList bins;
        bins.fill(0, 256);
        bins[255] = 1;
        return {{QStringLiteral("ok"), true}, {QStringLiteral("dryRun"), true},
                {QStringLiteral("skipped"), true},
                {QStringLiteral("channel"), channel},
                {QStringLiteral("bins"), bins},
                {QStringLiteral("peakValue"), 255},
                {QStringLiteral("peakCount"), 1},
                {QStringLiteral("pixelCount"), 1},
                {QStringLiteral("nonzeroBins"), 1},
                {QStringLiteral("lowPercentile"), 255},
                {QStringLiteral("highPercentile"), 255}};
    }
    QString error;
    const QImage image = imageFromJsValue(imageValue, &error);
    if (image.isNull())
        return visionError(error);
    const QRect rect = roiRect(roi, image.size(), &error);
    if (rect.isEmpty())
        return visionError(error);
    const QImage rgb = image.convertToFormat(QImage::Format_RGB32);
    if (rgb.isNull())
        return visionError(QStringLiteral("图像格式转换失败"));

    const QString ch = channel.trimmed().toLower();
    if (ch != QLatin1String("gray") && ch != QLatin1String("r")
        && ch != QLatin1String("g") && ch != QLatin1String("b")) {
        return visionError(QStringLiteral("不支持的直方图通道：%1（gray/r/g/b）")
                               .arg(channel));
    }

    QVector<qint64> bins(256, 0);
    for (int y = rect.top(); y <= rect.bottom(); ++y) {
        const QRgb *line = reinterpret_cast<const QRgb *>(rgb.constScanLine(y));
        for (int x = rect.left(); x <= rect.right(); ++x) {
            const int value = ch == QLatin1String("r") ? qRed(line[x])
                            : ch == QLatin1String("g") ? qGreen(line[x])
                            : ch == QLatin1String("b") ? qBlue(line[x])
                                                       : qGray(line[x]);
            ++bins[value];
        }
    }
    const qint64 total = qint64(rect.width()) * rect.height();
    qint64 peakCount = bins[0];
    int peakValue = 0;
    int nonzeroBins = 0;
    for (int i = 0; i < 256; ++i) {
        if (bins[i] > peakCount) {
            peakCount = bins[i];
            peakValue = i;
        }
        if (bins[i] > 0)
            ++nonzeroBins;
    }
    const double lowTarget = double(total) * 0.01;
    const double highTarget = double(total) * 0.99;
    int lowPercentile = 0, highPercentile = 255;
    qint64 cumulative = 0;
    bool lowFound = false, highFound = false;
    for (int i = 0; i < 256; ++i) {
        cumulative += bins[i];
        if (!lowFound && double(cumulative) >= lowTarget) {
            lowPercentile = i;
            lowFound = true;
        }
        if (!highFound && double(cumulative) >= highTarget) {
            highPercentile = i;
            highFound = true;
        }
    }

    QVariantList binList;
    binList.reserve(256);
    for (int i = 0; i < 256; ++i)
        binList.append(int(bins[i]));
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("channel"), ch},
            {QStringLiteral("bins"), binList},
            {QStringLiteral("peakValue"), peakValue},
            {QStringLiteral("peakCount"), int(peakCount)},
            {QStringLiteral("pixelCount"), int(total)},
            {QStringLiteral("nonzeroBins"), nonzeroBins},
            {QStringLiteral("lowPercentile"), lowPercentile},
            {QStringLiteral("highPercentile"), highPercentile}};
}

QVariantMap ScriptApi::otsuThreshold(const QJSValue &imageValue,
                                     const QVariantMap &roi) const
{
    noteOfflinePermitted(QStringLiteral("otsuThreshold"));
    if (m_dryRun) {
        return {{QStringLiteral("ok"), true}, {QStringLiteral("dryRun"), true},
                {QStringLiteral("skipped"), true},
                {QStringLiteral("threshold"), 255},
                {QStringLiteral("betweenClassVariance"), 0.0},
                {QStringLiteral("pixelCount"), 1}};
    }
    QString error;
    const QImage image = imageFromJsValue(imageValue, &error);
    if (image.isNull())
        return visionError(error);
    const QRect rect = roiRect(roi, image.size(), &error);
    if (rect.isEmpty())
        return visionError(error);
    const QImage rgb = image.convertToFormat(QImage::Format_RGB32);
    if (rgb.isNull())
        return visionError(QStringLiteral("图像格式转换失败"));

    qint64 bins[256] = {};
    for (int y = rect.top(); y <= rect.bottom(); ++y) {
        const QRgb *line = reinterpret_cast<const QRgb *>(rgb.constScanLine(y));
        for (int x = rect.left(); x <= rect.right(); ++x)
            ++bins[qGray(line[x])];
    }
    const double total = double(rect.width()) * rect.height();
    double sumAll = 0;
    for (int i = 0; i < 256; ++i)
        sumAll += double(i) * bins[i];

    double bestVariance = -1.0;
    int bestThreshold = -1;
    double w0 = 0, sum0 = 0;
    for (int t = 0; t < 256; ++t) {
        w0 += bins[t];
        if (w0 == 0)
            continue;
        const double w1 = total - w0;
        if (w1 <= 0)
            break;
        sum0 += double(t) * bins[t];
        const double mean0 = sum0 / w0;
        const double mean1 = (sumAll - sum0) / w1;
        const double diff = mean0 - mean1;
        const double variance = w0 * w1 * diff * diff / (total * total);
        if (variance > bestVariance) {
            bestVariance = variance;
            bestThreshold = t;
        }
    }
    if (bestThreshold < 0) {
        // 纯色图像：返回该灰度值作为阈值
        for (int i = 0; i < 256; ++i) {
            if (bins[i] > 0) {
                bestThreshold = i;
                break;
            }
        }
        bestVariance = 0.0;
    }
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("threshold"), bestThreshold},
            {QStringLiteral("betweenClassVariance"), bestVariance},
            {QStringLiteral("pixelCount"), int(total)}};
}

QVariantMap ScriptApi::findBlobs(const QJSValue &imageValue, const QVariantMap &roi,
                                 int threshold, bool invert, int minArea,
                                 int maxArea) const
{
    noteOfflinePermitted(QStringLiteral("findBlobs"));
    if (m_dryRun) {
        return {{QStringLiteral("ok"), true}, {QStringLiteral("dryRun"), true},
                {QStringLiteral("skipped"), true},
                {QStringLiteral("blobs"), QVariantList{
                    QVariantMap{{QStringLiteral("x"), 0}, {QStringLiteral("y"), 0},
                                {QStringLiteral("width"), 1},
                                {QStringLiteral("height"), 1},
                                {QStringLiteral("cx"), 0.0},
                                {QStringLiteral("cy"), 0.0},
                                {QStringLiteral("area"), 1}}}},
                {QStringLiteral("count"), 1}};
    }
    QString error;
    const QImage image = imageFromJsValue(imageValue, &error);
    if (image.isNull())
        return visionError(error);
    const QRect rect = roiRect(roi, image.size(), &error);
    if (rect.isEmpty())
        return visionError(error);

    const int w = rect.width();
    const int h = rect.height();
    QVector<bool> binary(w * h, false);
    for (int y = 0; y < h; ++y) {
        for (int x = 0; x < w; ++x) {
            const int g = grayAt(image, rect.left() + x, rect.top() + y);
            binary[y * w + x] = invert ? (g < threshold) : (g >= threshold);
        }
    }
    return analyzeBinaryBlobs(rect, binary, minArea, maxArea);
}

QVariantMap ScriptApi::thresholdImage(const QJSValue &imageValue,
                                      const QVariantMap &roi, int threshold,
                                      bool invert) const
{
    noteOfflinePermitted(QStringLiteral("thresholdImage"));
    if (m_dryRun) {
        QVariantMap result = dryRunImage();
        result.insert(QStringLiteral("foregroundPixels"), 0);
        return result;
    }
    QString error;
    const QImage image = imageFromJsValue(imageValue, &error);
    if (image.isNull())
        return visionError(error);
    const QRect rect = roiRect(roi, image.size(), &error);
    if (rect.isEmpty())
        return visionError(error);
    const QImage gray = image.convertToFormat(QImage::Format_Grayscale8);
    if (gray.isNull())
        return visionError(QStringLiteral("图像格式转换失败"));

    const int t = qBound(0, threshold, 255);
    QImage binary(image.size(), QImage::Format_RGBA8888);
    binary.fill(QColor(0, 0, 0, 255));
    qint64 foreground = 0;
    for (int y = rect.top(); y <= rect.bottom(); ++y) {
        const uchar *srcLine = gray.constScanLine(y);
        QRgb *outLine = reinterpret_cast<QRgb *>(binary.scanLine(y));
        for (int x = rect.left(); x <= rect.right(); ++x) {
            const bool fg = invert ? (srcLine[x] < t) : (srcLine[x] >= t);
            if (fg) {
                ++foreground;
                outLine[x] = qRgb(255, 255, 255);
            }
        }
    }
    const qint64 count = qint64(rect.width()) * rect.height();
    QVariantMap result = jsImageMap(binary, m_engine);
    result.insert(QStringLiteral("ok"), true);
    result.insert(QStringLiteral("threshold"), t);
    result.insert(QStringLiteral("invert"), invert);
    result.insert(QStringLiteral("foregroundCount"), int(foreground));
    result.insert(QStringLiteral("foregroundRatio"), double(foreground) / double(count));
    result.insert(QStringLiteral("pixelCount"), int(count));
    result.insert(QStringLiteral("roi"), QVariantMap{{QStringLiteral("x"), rect.x()},
                                                     {QStringLiteral("y"), rect.y()},
                                                     {QStringLiteral("width"), rect.width()},
                                                     {QStringLiteral("height"), rect.height()}});
    return result;
}

QVariantMap ScriptApi::morphology(const QJSValue &imageValue,
                                  const QString &operation, int kernelSize,
                                  const QVariantMap &roi) const
{
    noteOfflinePermitted(QStringLiteral("morphology"));
    if (m_dryRun)
        return dryRunImage();
    QString error;
    const QImage image = imageFromJsValue(imageValue, &error);
    if (image.isNull())
        return visionError(error);
    const QRect rect = roiRect(roi, image.size(), &error);
    if (rect.isEmpty())
        return visionError(error);
    const QString op = operation.trimmed().toLower();
    if (op != QLatin1String("erode") && op != QLatin1String("dilate")
        && op != QLatin1String("open") && op != QLatin1String("close")) {
        return visionError(QStringLiteral("不支持的形态学操作：%1（erode/dilate/open/close）")
                               .arg(operation));
    }
    int k = qBound(1, kernelSize, 15);
    if (k < 3)
        k = 3;
    if (k % 2 == 0)
        ++k;
    const int radius = k / 2;

    const QImage gray = image.convertToFormat(QImage::Format_Grayscale8);
    if (gray.isNull())
        return visionError(QStringLiteral("图像格式转换失败"));
    const int w = image.width();
    const int h = image.height();
    QVector<uchar> src(w * h, 0);
    for (int y = 0; y < h; ++y) {
        const uchar *line = gray.constScanLine(y);
        for (int x = 0; x < w; ++x)
            src[y * w + x] = line[x] >= 128 ? uchar(255) : uchar(0);
    }

    // 可分离方形核：先水平、再垂直做 min/max，O(w*h*k) 而不是 O(w*h*k^2)
    auto pass = [&](const QVector<uchar> &in, bool erode) {
        QVector<uchar> tmp = in;
        QVector<uchar> out = in;
        for (int y = rect.top(); y <= rect.bottom(); ++y) {
            for (int x = rect.left(); x <= rect.right(); ++x) {
                uchar best = erode ? uchar(255) : uchar(0);
                const int x0 = qMax(rect.left(), x - radius);
                const int x1 = qMin(rect.right(), x + radius);
                for (int xx = x0; xx <= x1; ++xx) {
                    const uchar v = in[y * w + xx];
                    best = erode ? qMin(best, v) : qMax(best, v);
                }
                tmp[y * w + x] = best;
            }
        }
        for (int x = rect.left(); x <= rect.right(); ++x) {
            for (int y = rect.top(); y <= rect.bottom(); ++y) {
                uchar best = erode ? uchar(255) : uchar(0);
                const int y0 = qMax(rect.top(), y - radius);
                const int y1 = qMin(rect.bottom(), y + radius);
                for (int yy = y0; yy <= y1; ++yy) {
                    const uchar v = tmp[yy * w + x];
                    best = erode ? qMin(best, v) : qMax(best, v);
                }
                out[y * w + x] = best;
            }
        }
        return out;
    };

    QVector<uchar> result = src;
    if (op == QLatin1String("erode"))
        result = pass(result, true);
    else if (op == QLatin1String("dilate"))
        result = pass(result, false);
    else if (op == QLatin1String("open"))
        result = pass(pass(result, true), false);
    else
        result = pass(pass(result, false), true);

    qint64 before = 0, after = 0, changed = 0;
    for (int y = rect.top(); y <= rect.bottom(); ++y) {
        for (int x = rect.left(); x <= rect.right(); ++x) {
            const bool fb = src[y * w + x] >= 128;
            const bool fa = result[y * w + x] >= 128;
            before += fb ? 1 : 0;
            after += fa ? 1 : 0;
            changed += fb != fa ? 1 : 0;
        }
    }

    QImage outImage(image.size(), QImage::Format_RGBA8888);
    for (int y = 0; y < h; ++y) {
        QRgb *line = reinterpret_cast<QRgb *>(outImage.scanLine(y));
        for (int x = 0; x < w; ++x)
            line[x] = result[y * w + x] >= 128 ? qRgb(255, 255, 255)
                                               : qRgb(0, 0, 0);
    }
    QVariantMap map = jsImageMap(outImage, m_engine);
    map.insert(QStringLiteral("ok"), true);
    map.insert(QStringLiteral("operation"), op);
    map.insert(QStringLiteral("kernelSize"), k);
    map.insert(QStringLiteral("foregroundBefore"), int(before));
    map.insert(QStringLiteral("foregroundAfter"), int(after));
    map.insert(QStringLiteral("changedPixels"), int(changed));
    map.insert(QStringLiteral("roi"), QVariantMap{{QStringLiteral("x"), rect.x()},
                                                  {QStringLiteral("y"), rect.y()},
                                                  {QStringLiteral("width"), rect.width()},
                                                  {QStringLiteral("height"), rect.height()}});
    return map;
}

QVariantMap ScriptApi::findBlobsBinary(const QJSValue &imageValue,
                                       const QVariantMap &roi, int minArea,
                                       int maxArea) const
{
    noteOfflinePermitted(QStringLiteral("findBlobsBinary"));
    if (m_dryRun) {
        return {{QStringLiteral("ok"), true}, {QStringLiteral("dryRun"), true},
                {QStringLiteral("skipped"), true},
                {QStringLiteral("blobs"), QVariantList{
                    QVariantMap{{QStringLiteral("x"), 0}, {QStringLiteral("y"), 0},
                                {QStringLiteral("width"), 1},
                                {QStringLiteral("height"), 1},
                                {QStringLiteral("cx"), 0.0},
                                {QStringLiteral("cy"), 0.0},
                                {QStringLiteral("area"), 1}}}},
                {QStringLiteral("count"), 1}};
    }
    QString error;
    const QImage image = imageFromJsValue(imageValue, &error);
    if (image.isNull())
        return visionError(error);
    const QRect rect = roiRect(roi, image.size(), &error);
    if (rect.isEmpty())
        return visionError(error);
    const QImage gray = image.convertToFormat(QImage::Format_Grayscale8);
    if (gray.isNull())
        return visionError(QStringLiteral("图像格式转换失败"));

    const int w = rect.width();
    const int h = rect.height();
    QVector<bool> binary(w * h, false);
    for (int y = 0; y < h; ++y) {
        const uchar *line = gray.constScanLine(rect.top() + y);
        for (int x = 0; x < w; ++x)
            binary[y * w + x] = line[rect.left() + x] >= 128;
    }
    return analyzeBinaryBlobs(rect, binary, minArea, maxArea);
}

QVariantMap ScriptApi::findLine(const QJSValue &imageValue,
                                const QVariantMap &caliper,
                                int gradientThreshold) const
{
    noteOfflinePermitted(QStringLiteral("findLine"));
    if (m_dryRun) {
        return {{QStringLiteral("ok"), true}, {QStringLiteral("dryRun"), true},
                {QStringLiteral("skipped"), true},
                {QStringLiteral("type"), QStringLiteral("line")},
                {QStringLiteral("slope"), 0.0},
                {QStringLiteral("intercept"), 0.0},
                {QStringLiteral("angle"), 0.0},
                {QStringLiteral("cx"), 0.0}, {QStringLiteral("cy"), 0.0},
                {QStringLiteral("rms"), 0.0},
                {QStringLiteral("edgeCount"), 0}};
    }
    QString error;
    const QImage image = imageFromJsValue(imageValue, &error);
    if (image.isNull())
        return visionError(error);
    return VisionTools::findLine(image, caliper, gradientThreshold);
}

QVariantMap ScriptApi::findCircle(const QJSValue &imageValue,
                                  const QVariantMap &caliper,
                                  int gradientThreshold) const
{
    noteOfflinePermitted(QStringLiteral("findCircle"));
    if (m_dryRun) {
        return {{QStringLiteral("ok"), true}, {QStringLiteral("dryRun"), true},
                {QStringLiteral("skipped"), true},
                {QStringLiteral("type"), QStringLiteral("circle")},
                {QStringLiteral("cx"), 0.0}, {QStringLiteral("cy"), 0.0},
                {QStringLiteral("radius"), 1.0},
                {QStringLiteral("rms"), 0.0},
                {QStringLiteral("edgeCount"), 0}};
    }
    QString error;
    const QImage image = imageFromJsValue(imageValue, &error);
    if (image.isNull())
        return visionError(error);
    return VisionTools::findCircle(image, caliper, gradientThreshold);
}

QVariantMap ScriptApi::createTemplate(const QJSValue &imageValue,
                                      const QVariantMap &roi,
                                      const QString &name) const
{
    if (m_dryRun) {
        QVariantMap result = dryRunImage();
        result.insert(QStringLiteral("name"), name);
        result.insert(QStringLiteral("saved"), false);
        result.insert(QStringLiteral("path"), QString());
        return result;
    }
    QString error;
    const QImage image = imageFromJsValue(imageValue, &error);
    if (image.isNull())
        return visionError(error);
    const QRect rect = roiRect(roi, image.size(), &error);
    if (rect.isEmpty())
        return visionError(error);
    QImage templ = image.copy(rect).convertToFormat(QImage::Format_RGBA8888);
    if (templ.isNull())
        return visionError(QStringLiteral("模板创建失败"));

    bool saved = false;
    QString savedPath;
    if (!name.trimmed().isEmpty()) {
        QDir().mkpath(templateDirectory());
        savedPath = templatePath(name);
        saved = templ.save(savedPath, "PNG");
        if (!saved)
            return visionError(QStringLiteral("模板保存失败：") + savedPath);
    }
    const QByteArray bytes(reinterpret_cast<const char *>(templ.constBits()),
                           templ.sizeInBytes());
    QJSValue typed = m_engine ? m_engine->newUint8Array(bytes) : QJSValue();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("width"), templ.width()},
            {QStringLiteral("height"), templ.height()},
            {QStringLiteral("data"), QVariant::fromValue(typed)},
            {QStringLiteral("name"), name},
            {QStringLiteral("saved"), saved},
            {QStringLiteral("path"), savedPath}};
}

QVariantMap ScriptApi::loadTemplate(const QString &name) const
{
    const QString path = templatePath(name);
    QImage templ(path);
    if (templ.isNull())
        return visionError(QStringLiteral("模板不存在：") + path);
    templ = templ.convertToFormat(QImage::Format_RGBA8888);
    const QByteArray bytes(reinterpret_cast<const char *>(templ.constBits()),
                           templ.sizeInBytes());
    QJSValue typed = m_engine ? m_engine->newUint8Array(bytes) : QJSValue();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("width"), templ.width()},
            {QStringLiteral("height"), templ.height()},
            {QStringLiteral("data"), QVariant::fromValue(typed)},
            {QStringLiteral("name"), name},
            {QStringLiteral("path"), path}};
}

QVariantMap ScriptApi::matchTemplate(const QJSValue &imageValue,
                                     const QJSValue &templateValue,
                                     const QVariantMap &searchRoi,
                                     double threshold) const
{
    noteOfflinePermitted(QStringLiteral("matchTemplate"));
    if (m_dryRun) {
        return {{QStringLiteral("ok"), true}, {QStringLiteral("dryRun"), true},
                {QStringLiteral("skipped"), true},
                {QStringLiteral("x"), 0}, {QStringLiteral("y"), 0},
                {QStringLiteral("width"), 1}, {QStringLiteral("height"), 1},
                {QStringLiteral("score"), 1.0},
                {QStringLiteral("cx"), 0.5}, {QStringLiteral("cy"), 0.5}};
    }
    QString error;
    const QImage image = imageFromJsValue(imageValue, &error);
    if (image.isNull())
        return visionError(error);
    const QImage templ = templateImageFromValue(templateValue, &error);
    if (templ.isNull())
        return visionError(error);

    QRect search = searchRoi.isEmpty()
            ? QRect(0, 0, image.width(), image.height())
            : roiRect(searchRoi, image.size(), &error);
    if (search.isEmpty())
        return visionError(error);
    if (templ.width() > search.width() || templ.height() > search.height())
        return visionError(QStringLiteral("模板大于搜索区域"));

    const int tw = templ.width(), th = templ.height();
    QVector<int> tv(tw * th);
    double tMean = 0;
    for (int y = 0; y < th; ++y) {
        for (int x = 0; x < tw; ++x) {
            const int g = grayAt(templ, x, y);
            tv[y * tw + x] = g;
            tMean += g;
        }
    }
    tMean /= double(tw * th);
    double tVar = 0;
    for (int i = 0; i < tv.size(); ++i) {
        const double d = tv[i] - tMean;
        tv[i] = int(d);
        tVar += d * d;
    }

    auto scoreAt = [&](int ox, int oy) {
        double mean = 0;
        for (int y = 0; y < th; ++y)
            for (int x = 0; x < tw; ++x)
                mean += grayAt(image, ox + x, oy + y);
        mean /= double(tw * th);
        double cross = 0, ivar = 0;
        for (int y = 0; y < th; ++y) {
            for (int x = 0; x < tw; ++x) {
                const double iv = grayAt(image, ox + x, oy + y) - mean;
                cross += tv[y * tw + x] * iv;
                ivar += iv * iv;
            }
        }
        if (tVar < 1e-9 || ivar < 1e-9)
            return 0.0;
        return cross / std::sqrt(tVar * ivar);
    };

    const int searchPixels = search.width() * search.height();
    const int step = qMax(1, int(std::sqrt(double(searchPixels) / 40000.0)));
    const int searchStepsX = (search.width() - tw) / step + 1;
    const int searchStepsY = (search.height() - th) / step + 1;
    const qint64 operations = qint64(qMax(1, searchStepsX)) * qMax(1, searchStepsY)
            * qint64(tw) * qint64(th);
    if (operations > 150000000LL)
        return visionError(QStringLiteral("模板或搜索区域过大，请缩小搜索 ROI 或模板"));
    double bestScore = -2.0;
    int bestX = search.left(), bestY = search.top();
    for (int y = search.top(); y + th - 1 <= search.bottom(); y += step) {
        for (int x = search.left(); x + tw - 1 <= search.right(); x += step) {
            const double score = scoreAt(x, y);
            if (score > bestScore) {
                bestScore = score; bestX = x; bestY = y;
            }
        }
    }
    for (int y = qMax(search.top(), bestY - step); y <= qMin(search.bottom(), bestY + step); ++y) {
        for (int x = qMax(search.left(), bestX - step); x <= qMin(search.right(), bestX + step); ++x) {
            if (x + tw - 1 > search.right() || y + th - 1 > search.bottom())
                continue;
            const double score = scoreAt(x, y);
            if (score > bestScore) {
                bestScore = score; bestX = x; bestY = y;
            }
        }
    }
    if (bestScore < threshold)
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("模板匹配低于阈值")},
                {QStringLiteral("x"), bestX}, {QStringLiteral("y"), bestY},
                {QStringLiteral("score"), bestScore}};
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("x"), bestX}, {QStringLiteral("y"), bestY},
            {QStringLiteral("width"), tw}, {QStringLiteral("height"), th},
            {QStringLiteral("score"), bestScore},
            {QStringLiteral("cx"), bestX + tw / 2.0},
            {QStringLiteral("cy"), bestY + th / 2.0}};
}

QVariantMap ScriptApi::compareImages(const QJSValue &referenceValue,
                                     const QJSValue &currentValue,
                                     const QVariantMap &roi, int tolerance,
                                     double maxChangedRatio)
{
    noteOfflinePermitted(QStringLiteral("compareImages"));
    if (m_dryRun) {
        return {{QStringLiteral("ok"), true}, {QStringLiteral("dryRun"), true},
                {QStringLiteral("skipped"), true},
                {QStringLiteral("meanAbsDiff"), 0.0},
                {QStringLiteral("maxDiff"), 0},
                {QStringLiteral("changedPixels"), 0},
                {QStringLiteral("changedRatio"), 0.0},
                {QStringLiteral("pass"), true},
                {QStringLiteral("tolerance"), tolerance},
                {QStringLiteral("maxChangedRatio"), maxChangedRatio},
                {QStringLiteral("pixelCount"), 1},
                {QStringLiteral("diffImagePath"), QString()}};
    }
    QString error;
    const QImage reference = imageFromPathOrValue(referenceValue, &error);
    if (reference.isNull())
        return visionError(error);
    const QImage current = imageFromPathOrValue(currentValue, &error);
    if (current.isNull())
        return visionError(error);
    if (reference.size() != current.size()) {
        return visionError(QStringLiteral("图像尺寸不一致：参考 %1x%2，当前 %3x%4；"
                                          "请先用 matchTemplate 对齐或统一分辨率")
                               .arg(reference.width()).arg(reference.height())
                               .arg(current.width()).arg(current.height()));
    }
    const QRect rect = roiRect(roi, reference.size(), &error);
    if (rect.isEmpty())
        return visionError(error);
    const int pixelTolerance = qMax(0, tolerance);

    const QImage refGray = reference.convertToFormat(QImage::Format_Grayscale8);
    const QImage curGray = current.convertToFormat(QImage::Format_Grayscale8);
    // 差异可视化：参考图为底，超差像素标红
    QImage diff = reference.convertToFormat(QImage::Format_RGBA8888);
    if (refGray.isNull() || curGray.isNull() || diff.isNull())
        return visionError(QStringLiteral("图像格式转换失败"));

    qint64 sumAbs = 0;
    int maxDiff = 0;
    qint64 changed = 0;
    for (int y = rect.top(); y <= rect.bottom(); ++y) {
        const uchar *refLine = refGray.constScanLine(y);
        const uchar *curLine = curGray.constScanLine(y);
        QRgb *diffLine = reinterpret_cast<QRgb *>(diff.scanLine(y));
        for (int x = rect.left(); x <= rect.right(); ++x) {
            const int delta = qAbs(int(refLine[x]) - int(curLine[x]));
            sumAbs += delta;
            maxDiff = qMax(maxDiff, delta);
            if (delta > pixelTolerance) {
                ++changed;
                diffLine[x] = qRgb(255, 40, 40);
            }
        }
    }
    const qint64 count = qint64(rect.width()) * rect.height();
    const double changedRatio = double(changed) / double(count);
    const bool pass = changedRatio <= qMax(0.0, maxChangedRatio);

    QString diffPath;
    if (!m_resultCache)
        m_resultCache.reset(new TempImageCache(QStringLiteral("result"), 200,
                                               QStringLiteral("jpg")));
    QImage display = diff;
    constexpr int kMaxDisplayDimension = 1600;
    if (display.width() > kMaxDisplayDimension
            || display.height() > kMaxDisplayDimension) {
        display = display.scaled(kMaxDisplayDimension, kMaxDisplayDimension,
                                 Qt::KeepAspectRatio, Qt::SmoothTransformation);
    }
    diffPath = m_resultCache->save(display, nullptr);
    if (!diffPath.isEmpty() && m_engine)
        m_engine->setResultImageUrl(diffPath);

    return {{QStringLiteral("ok"), true},
            {QStringLiteral("meanAbsDiff"), double(sumAbs) / double(count)},
            {QStringLiteral("maxDiff"), maxDiff},
            {QStringLiteral("changedPixels"), int(changed)},
            {QStringLiteral("changedRatio"), changedRatio},
            {QStringLiteral("pass"), pass},
            {QStringLiteral("tolerance"), pixelTolerance},
            {QStringLiteral("maxChangedRatio"), maxChangedRatio},
            {QStringLiteral("pixelCount"), int(count)},
            {QStringLiteral("roi"), QVariantMap{{QStringLiteral("x"), rect.x()},
                                                {QStringLiteral("y"), rect.y()},
                                                {QStringLiteral("width"), rect.width()},
                                                {QStringLiteral("height"), rect.height()}}},
            {QStringLiteral("diffImagePath"), diffPath}};
}

QVariantMap ScriptApi::decodeBarcodes(const QJSValue &imageValue,
                                      const QVariantMap &roi,
                                      const QVariant &formats) const
{
    noteOfflinePermitted(QStringLiteral("decodeBarcodes"));
    if (m_dryRun) {
        return {{QStringLiteral("ok"), true}, {QStringLiteral("dryRun"), true},
                {QStringLiteral("skipped"), true},
                {QStringLiteral("count"), 0},
                {QStringLiteral("barcodes"), QVariantList{}}};
    }
#ifdef MACHINEVISION_WITH_ZXING
    QString error;
    const QImage image = imageFromJsValue(imageValue, &error);
    if (image.isNull())
        return visionError(error);

    QRect searchRect = image.rect();
    if (!roi.isEmpty()) {
        searchRect = roiRect(roi, image.size(), &error);
        if (searchRect.isEmpty())
            return visionError(error);
    }
    QImage searchImage = image.copy(searchRect).convertToFormat(QImage::Format_Grayscale8);
    if (searchImage.isNull())
        return visionError(QStringLiteral("条码识别图像转换失败"));

    QString formatText;
    if (formats.metaType().id() == QMetaType::QVariantList) {
        QStringList parts;
        for (const QVariant &value : formats.toList()) {
            const QString part = value.toString().trimmed();
            if (!part.isEmpty())
                parts.append(part);
        }
        formatText = parts.join(QLatin1Char(','));
    } else {
        formatText = formats.toString().trimmed();
    }
    if (formatText.isEmpty())
        formatText = QStringLiteral("Any");

    ZXing::ReaderOptions options;
    try {
        options.setFormats(ZXing::BarcodeFormatsFromString(formatText.toStdString()));
    } catch (const std::exception &) {
        return visionError(QStringLiteral("不支持的条码格式：%1").arg(formatText));
    }
    options.setTryHarder(true)
            .setTryRotate(true)
            .setTryInvert(true)
            .setReturnErrors(false);

    const ZXing::ImageView view(searchImage.constBits(), searchImage.width(),
                                searchImage.height(), ZXing::ImageFormat::Lum,
                                static_cast<int>(searchImage.bytesPerLine()));
    const ZXing::Barcodes decoded = ZXing::ReadBarcodes(view, options);
    QVariantList results;
    for (const ZXing::Barcode &barcode : decoded) {
        if (!barcode.isValid())
            continue;
        QVariantList points;
        int minX = image.width();
        int minY = image.height();
        int maxX = 0;
        int maxY = 0;
        for (const auto &point : barcode.position()) {
            const int x = point.x + searchRect.x();
            const int y = point.y + searchRect.y();
            points.append(QVariantMap{{QStringLiteral("x"), x}, {QStringLiteral("y"), y}});
            minX = qMin(minX, x);
            minY = qMin(minY, y);
            maxX = qMax(maxX, x);
            maxY = qMax(maxY, y);
        }
        const QByteArray bytes(reinterpret_cast<const char *>(barcode.bytes().data()),
                               static_cast<qsizetype>(barcode.bytes().size()));
        results.append(QVariantMap{
            {QStringLiteral("text"), QString::fromStdString(barcode.text())},
            {QStringLiteral("format"), QString::fromStdString(ZXing::ToString(barcode.format()))},
            {QStringLiteral("contentType"),
             QString::fromStdString(ZXing::ToString(barcode.contentType()))},
            {QStringLiteral("bytesBase64"), QString::fromLatin1(bytes.toBase64())},
            {QStringLiteral("ecLevel"), QString::fromStdString(barcode.ecLevel())},
            {QStringLiteral("symbologyIdentifier"),
             QString::fromStdString(barcode.symbologyIdentifier())},
            {QStringLiteral("orientation"), barcode.orientation()},
            {QStringLiteral("mirrored"), barcode.isMirrored()},
            {QStringLiteral("inverted"), barcode.isInverted()},
            {QStringLiteral("points"), points},
            {QStringLiteral("box"), QVariantMap{
                 {QStringLiteral("x"), minX}, {QStringLiteral("y"), minY},
                 {QStringLiteral("width"), maxX - minX},
                 {QStringLiteral("height"), maxY - minY}}}
        });
    }
    QVariantMap result{
        {QStringLiteral("ok"), !results.isEmpty()},
        {QStringLiteral("count"), results.size()},
        {QStringLiteral("barcodes"), results},
        {QStringLiteral("formats"), formatText}
    };
    if (!results.isEmpty())
        result.insert(QStringLiteral("primary"), results.first());
    else
        result.insert(QStringLiteral("error"), QStringLiteral("未识别到条码或二维码"));
    return result;
#else
    Q_UNUSED(imageValue)
    Q_UNUSED(roi)
    Q_UNUSED(formats)
    return visionError(QStringLiteral("当前构建未启用 ZXing 条码识别"));
#endif
}

QVariantMap ScriptApi::decodeBarcode(const QJSValue &imageValue,
                                     const QVariantMap &roi,
                                     const QVariant &formats) const
{
    if (m_dryRun) {
        return {{QStringLiteral("ok"), true}, {QStringLiteral("dryRun"), true},
                {QStringLiteral("skipped"), true}, {QStringLiteral("count"), 0}};
    }
    const QVariantMap result = decodeBarcodes(imageValue, roi, formats);
    if (!result.value(QStringLiteral("ok")).toBool())
        return result;
    QVariantMap primary = result.value(QStringLiteral("primary")).toMap();
    primary.insert(QStringLiteral("ok"), true);
    primary.insert(QStringLiteral("count"), result.value(QStringLiteral("count")));
    return primary;
}

QVariantMap ScriptApi::recognizeText(const QJSValue &imageValue,
                                     const QVariantMap &roi,
                                     const QVariantMap &options) const
{
    noteOfflinePermitted(QStringLiteral("recognizeText"));
    if (m_dryRun) {
        return {{QStringLiteral("ok"), true}, {QStringLiteral("dryRun"), true},
                {QStringLiteral("skipped"), true},
                {QStringLiteral("text"), QString()},
                {QStringLiteral("confidence"), 0.0}};
    }
#ifdef MACHINEVISION_WITH_TESSERACT
    QString error;
    const QImage image = imageFromJsValue(imageValue, &error);
    if (image.isNull())
        return visionError(error);

    QRect searchRect = image.rect();
    if (!roi.isEmpty()) {
        searchRect = roiRect(roi, image.size(), &error);
        if (searchRect.isEmpty())
            return visionError(error);
    }
    QImage gray = image.copy(searchRect).convertToFormat(QImage::Format_Grayscale8);
    if (gray.isNull())
        return visionError(QStringLiteral("OCR 图像转换失败"));

    QString language = options.value(QStringLiteral("lang"),
                                     QStringLiteral("eng")).toString().trimmed();
    if (language.isEmpty())
        language = QStringLiteral("eng");
    const int psm = qBound(0, options.value(QStringLiteral("psm"), 6).toInt(), 13);
    const QString whitelist = options.value(QStringLiteral("whitelist")).toString();
    const QVariantMap tessdata = TessdataResolver::resolveEffectiveTessdata();
    const QString resolutionError = tessdata.value(QStringLiteral("error")).toString();
    if (!resolutionError.isEmpty())
        return visionError(resolutionError);
    const QString dataPath = tessdata.value(QStringLiteral("dataPath")).toString();

    tesseract::TessBaseAPI api;
    const QByteArray languageBytes = language.toUtf8();
    const QByteArray dataPathBytes = dataPath.toUtf8();
    if (api.Init(dataPath.isEmpty() ? nullptr : dataPathBytes.constData(),
                 languageBytes.constData()) != 0) {
        return visionError(QStringLiteral("Tesseract 初始化失败，请检查语言包：%1")
                           .arg(language));
    }
    api.SetPageSegMode(static_cast<tesseract::PageSegMode>(psm));
    if (!whitelist.isEmpty()) {
        const QByteArray whitelistBytes = whitelist.toUtf8();
        api.SetVariable("tessedit_char_whitelist", whitelistBytes.constData());
    }
    api.SetImage(static_cast<const unsigned char *>(gray.constBits()), gray.width(),
                 gray.height(), 1, static_cast<int>(gray.bytesPerLine()));
    if (api.Recognize(nullptr) != 0)
        return visionError(QStringLiteral("Tesseract 识别失败"));

    char *utf8 = api.GetUTF8Text();
    QString text = utf8 ? QString::fromUtf8(utf8).trimmed() : QString();
    delete[] utf8;
    const int meanConfidence = api.MeanTextConf();

    QVariantList words;
    tesseract::ResultIterator *iterator = api.GetIterator();
    if (iterator) {
        do {
            if (iterator->Empty(tesseract::RIL_WORD))
                continue;
            char *wordText = iterator->GetUTF8Text(tesseract::RIL_WORD);
            const QString word = wordText ? QString::fromUtf8(wordText).trimmed() : QString();
            delete[] wordText;
            if (word.isEmpty())
                continue;
            int left = 0, top = 0, right = 0, bottom = 0;
            iterator->BoundingBox(tesseract::RIL_WORD, &left, &top, &right, &bottom);
            words.append(QVariantMap{
                {QStringLiteral("text"), word},
                {QStringLiteral("confidence"), iterator->Confidence(tesseract::RIL_WORD)},
                {QStringLiteral("box"), QVariantMap{
                     {QStringLiteral("x"), left + searchRect.x()},
                     {QStringLiteral("y"), top + searchRect.y()},
                     {QStringLiteral("width"), right - left},
                     {QStringLiteral("height"), bottom - top}}}
            });
        } while (iterator->Next(tesseract::RIL_WORD));
        delete iterator;
    }

    QVariantMap result{
        {QStringLiteral("ok"), !text.isEmpty()},
        {QStringLiteral("text"), text},
        {QStringLiteral("confidence"), meanConfidence},
        {QStringLiteral("language"), language},
        {QStringLiteral("psm"), psm},
        {QStringLiteral("count"), words.size()},
        {QStringLiteral("words"), words}
    };
    if (text.isEmpty())
        result.insert(QStringLiteral("error"), QStringLiteral("未识别到文字"));
    return result;
#else
    Q_UNUSED(imageValue)
    Q_UNUSED(roi)
    Q_UNUSED(options)
    return visionError(QStringLiteral("当前构建未启用 Tesseract OCR"));
#endif
}

QVariantMap ScriptApi::showOverlay(const QJSValue &imageValue,
                                   const QVariantList &primitives)
{
    noteOfflinePermitted(QStringLiteral("showOverlay"));
    if (m_dryRun)
        return dryRunImage();
    if (!m_engine)
        return visionError(QStringLiteral("脚本引擎未连接"));
    QString error;
    QImage image = imageFromJsValue(imageValue, &error);
    if (image.isNull())
        return visionError(error);
    image = image.convertToFormat(QImage::Format_RGBA8888);

    QPainter painter(&image);
    painter.setRenderHint(QPainter::Antialiasing, true);
    for (const QVariant &value : primitives) {
        const QVariantMap p = value.toMap();
        const QString type = p.value(QStringLiteral("type")).toString().toLower();
        const QColor defaultColor = type == QStringLiteral("error")
                ? QColor(QStringLiteral("#E5484D")) : QColor(QStringLiteral("#26D07C"));
        QColor color = p.value(QStringLiteral("color")).toString().isEmpty()
                ? defaultColor
                : QColor(p.value(QStringLiteral("color")).toString());
        if (!color.isValid())
            color = defaultColor;
        color.setAlphaF(qBound(0.0, p.value(QStringLiteral("opacity"), 1.0).toDouble(), 1.0));
        const int width = qMax(1, p.value(QStringLiteral("width"), 2).toInt());
        QPen pen(color, width);
        painter.setPen(pen);
        if (type == QStringLiteral("line")) {
            painter.drawLine(QPointF(p.value(QStringLiteral("x1")).toDouble(),
                                     p.value(QStringLiteral("y1")).toDouble()),
                             QPointF(p.value(QStringLiteral("x2")).toDouble(),
                                     p.value(QStringLiteral("y2")).toDouble()));
        } else if (type == QStringLiteral("rect") || type == QStringLiteral("roi")) {
            painter.drawRect(QRectF(p.value(QStringLiteral("x")).toDouble(),
                                    p.value(QStringLiteral("y")).toDouble(),
                                    p.value(QStringLiteral("width")).toDouble(),
                                    p.value(QStringLiteral("height")).toDouble()));
        } else if (type == QStringLiteral("circle")) {
            const double cx = p.value(QStringLiteral("cx")).toDouble();
            const double cy = p.value(QStringLiteral("cy")).toDouble();
            const double radius = p.value(QStringLiteral("radius")).toDouble();
            painter.drawEllipse(QPointF(cx, cy), radius, radius);
            painter.drawLine(QPointF(cx - 4, cy), QPointF(cx + 4, cy));
            painter.drawLine(QPointF(cx, cy - 4), QPointF(cx, cy + 4));
        } else if (type == QStringLiteral("cross")) {
            const double x = p.value(QStringLiteral("x")).toDouble();
            const double y = p.value(QStringLiteral("y")).toDouble();
            const double size = p.value(QStringLiteral("size"), 12).toDouble();
            painter.drawLine(QPointF(x - size, y), QPointF(x + size, y));
            painter.drawLine(QPointF(x, y - size), QPointF(x, y + size));
        } else if (type == QStringLiteral("text")) {
            QFont font = painter.font();
            font.setPixelSize(qMax(8, p.value(QStringLiteral("size"), 14).toInt()));
            font.setBold(true);
            painter.setFont(font);
            painter.drawText(QPointF(p.value(QStringLiteral("x")).toDouble(),
                                     p.value(QStringLiteral("y")).toDouble()),
                             p.value(QStringLiteral("text")).toString());
        }
    }
    painter.end();

    if (!m_resultCache)
        m_resultCache.reset(new TempImageCache(QStringLiteral("result_overlay"), 200,
                                               QStringLiteral("jpg")));
    QImage display = image;
    constexpr int kMaxDisplayDimension = 1600;
    if (display.width() > kMaxDisplayDimension
            || display.height() > kMaxDisplayDimension) {
        display = display.scaled(kMaxDisplayDimension, kMaxDisplayDimension,
                                 Qt::KeepAspectRatio, Qt::SmoothTransformation);
    }
    const QString path = m_resultCache->save(display, nullptr);
    if (path.isEmpty())
        return visionError(QStringLiteral("叠加结果图保存失败"));
    m_engine->setResultImageUrl(path);
    return {{QStringLiteral("ok"), true}, {QStringLiteral("imagePath"), path},
            {QStringLiteral("primitiveCount"), primitives.size()}};
}

QVariantMap ScriptApi::loadImage(const QString &path) const
{
    noteOfflinePermitted(QStringLiteral("loadImage"));
    QImage image(path);
    if (image.isNull())
        return visionError(QStringLiteral("无法读取图片：") + path);
    image = image.convertToFormat(QImage::Format_RGBA8888);
    const QByteArray bytes(reinterpret_cast<const char *>(image.constBits()),
                           image.sizeInBytes());
    QJSValue typed = m_engine ? m_engine->newUint8Array(bytes) : QJSValue();
    return {{QStringLiteral("ok"), true},
            {QStringLiteral("width"), image.width()},
            {QStringLiteral("height"), image.height()},
            {QStringLiteral("data"), QVariant::fromValue(typed)},
            {QStringLiteral("imagePath"), path},
            {QStringLiteral("imageOrigin"), QStringLiteral("offline")},
            {QStringLiteral("operationMode"), effectiveOperationMode()}};
}

QStringList ScriptApi::listImages(const QString &directory) const
{
    noteOfflinePermitted(QStringLiteral("listImages"));
    QDir dir(directory);
    const QStringList names = dir.entryList(
        {QStringLiteral("*.png"), QStringLiteral("*.jpg"), QStringLiteral("*.jpeg"),
         QStringLiteral("*.bmp"), QStringLiteral("*.tif"), QStringLiteral("*.tiff")},
        QDir::Files, QDir::Name);
    QStringList result;
    result.reserve(names.size());
    for (const QString &name : names)
        result.append(dir.absoluteFilePath(name));
    return result;
}

QVariantMap ScriptApi::imageToBase64(const QJSValue &imageValue,
                                     const QString &format, int quality) const
{
    noteOfflinePermitted(QStringLiteral("imageToBase64"));
    QString error;
    const QImage image = imageFromJsValue(imageValue, &error);
    if (image.isNull())
        return visionError(error);

    QString fmt = format.trimmed().toLower();
    if (fmt == QLatin1String("jpg"))
        fmt = QStringLiteral("jpeg");
    if (fmt != QLatin1String("jpeg") && fmt != QLatin1String("png"))
        return visionError(QStringLiteral("不支持的图像格式：%1（仅 jpeg/png）").arg(format));

    QByteArray bytes;
    QBuffer buffer(&bytes);
    if (!buffer.open(QIODevice::WriteOnly))
        return visionError(QStringLiteral("图像编码失败"));
    const int q = (fmt == QLatin1String("png")) ? -1 : qBound(0, quality, 100);
    if (!image.save(&buffer, fmt.toLatin1().constData(), q))
        return visionError(QStringLiteral("图像编码失败"));
    buffer.close();

    return {{QStringLiteral("ok"), true},
            {QStringLiteral("base64"), QString::fromLatin1(bytes.toBase64())},
            {QStringLiteral("format"), fmt},
            {QStringLiteral("width"), image.width()},
            {QStringLiteral("height"), image.height()},
            {QStringLiteral("byteCount"), int(bytes.size())}};
}

QVariantMap ScriptApi::pixelToMachine(const QString &cameraName, double pixelX,
                                      double pixelY) const
{
    noteOfflinePermitted(QStringLiteral("pixelToMachine(%1)").arg(cameraName));
    if (!m_calibrationManager) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("标定管理器未配置")}};
    }
    QVariantMap result;
    invokeBlocking(m_calibrationManager, "mapPixelForCamera",
                   Q_RETURN_ARG(QVariantMap, result),
                   Q_ARG(QString, cameraName), Q_ARG(double, pixelX), Q_ARG(double, pixelY));
    return result;
}

QVariantMap ScriptApi::mapPixel(const QString &profileName, double pixelX,
                                double pixelY) const
{
    noteOfflinePermitted(QStringLiteral("mapPixel(%1)").arg(profileName));
    if (!m_calibrationManager) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("标定管理器未配置")}};
    }
    QVariantMap result;
    invokeBlocking(m_calibrationManager, "mapPixel",
                   Q_RETURN_ARG(QVariantMap, result), Q_ARG(QString, profileName),
                   Q_ARG(double, pixelX), Q_ARG(double, pixelY));
    return result;
}

QVariantMap ScriptApi::pixelToMachineWithAngle(const QString &cameraName, double pixelX,
                                               double pixelY, double angleDegrees) const
{
    noteOfflinePermitted(QStringLiteral("pixelToMachineWithAngle(%1)").arg(cameraName));
    if (!m_calibrationManager) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("标定管理器未配置")}};
    }
    QVariantMap profileInfo;
    invokeBlocking(m_calibrationManager, "profileForCamera",
                   Q_RETURN_ARG(QVariantMap, profileInfo), Q_ARG(QString, cameraName));
    const QString profileName = profileInfo.value(QStringLiteral("name")).toString();
    if (profileName.isEmpty())
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("相机未标定：%1").arg(cameraName)}};
    QVariantMap result;
    invokeBlocking(m_calibrationManager, "mapPixelWithAngle",
                   Q_RETURN_ARG(QVariantMap, result), Q_ARG(QString, profileName),
                   Q_ARG(double, pixelX), Q_ARG(double, pixelY),
                   Q_ARG(double, angleDegrees));
    return result;
}

QVariantMap ScriptApi::calibrationInfo(const QString &cameraName) const
{
    noteOfflinePermitted(QStringLiteral("calibrationInfo(%1)").arg(cameraName));
    if (!m_calibrationManager)
        return {};
    QVariantMap result;
    invokeBlocking(m_calibrationManager, "profileForCamera",
                   Q_RETURN_ARG(QVariantMap, result), Q_ARG(QString, cameraName));
    return result;
}

QVariantMap ScriptApi::runMotionAction(const QString &action, const QVariant &target,
                                       const QString &description)
{
    if (!m_motionManager) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("运动管理器未配置")}};
    }
    if (!beginControlledAction(QStringLiteral("motion:") + description)) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("执行已暂停或停止")}};
    }

    QVariantMap result = m_motionManager->executeSynchronously(action, target);
    completeControlledAction();

    const bool ok = result.value(QStringLiteral("ok")).toBool();
    const QString message = result.value(QStringLiteral("message")).toString();
    if (!ok) {
        if (!result.contains(QStringLiteral("error")))
            result.insert(QStringLiteral("error"), message);
        log(QStringLiteral("错误: ") + description + QStringLiteral("失败：") + message);
    }
    return result;
}

// ========== 工具 ==========

void ScriptApi::log(const QString &msg)
{
    // 输出日志消息到控制台和系统日志
    // 如果有日志前缀，会自动添加到消息前面
    qDebug().noquote() << "[Script]" << msg;
    if (m_engine)
        m_engine->publishScriptOutput(msg);
    if (m_logger) {
        QString line = m_logPrefix.isEmpty() ? msg : (m_logPrefix + ": " + msg);
        if (msg.startsWith(QStringLiteral("错误:"))
                || msg.startsWith(QStringLiteral("错误："))) {
            invokeQueued(m_logger, "logError", Q_ARG(QString, line));
        } else if (msg.startsWith(QStringLiteral("警告:"))
                   || msg.startsWith(QStringLiteral("警告："))) {
            invokeQueued(m_logger, "logWarning", Q_ARG(QString, line));
        } else {
            invokeQueued(m_logger, "append", Q_ARG(QString, line));
        }
    }
}

qint64 ScriptApi::now() const
{
    // 获取当前时间的毫秒级时间戳
    return QDateTime::currentMSecsSinceEpoch();
}

QVariantMap ScriptApi::breakpoint(const QString &label)
{
    const QString name = label.trimmed().isEmpty() ? QStringLiteral("breakpoint") : label.trimmed();
    if (cancellationRequested())
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("脚本已停止")},
                {QStringLiteral("label"), name}};
    if (m_engine && m_engine->debugSessionActive()) {
        log(QStringLiteral("断点: ") + name);
        m_engine->publishBreakpoint(name);
        return {{QStringLiteral("ok"), true}, {QStringLiteral("paused"), true},
                {QStringLiteral("label"), name}};
    }
    if (!m_executionController) {
        log(QStringLiteral("警告: 断点 ") + name + QStringLiteral(" 未连接执行控制器，已跳过"));
        return {{QStringLiteral("ok"), true}, {QStringLiteral("paused"), false},
                {QStringLiteral("label"), name}};
    }
    if (controllerMode() == ExecutionController::Stopped) {
        log(QStringLiteral("警告: 执行已停止，断点未生效: ") + name);
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("执行已停止")},
                {QStringLiteral("label"), name}};
    }

    log(QStringLiteral("断点: ") + name);
    if (m_engine)
        m_engine->publishBreakpoint(name);
    const QString reason = QStringLiteral("脚本断点: ") + name;
    invokeBlockingVoid(m_executionController, "requestPause", Q_ARG(QString, reason));
    if (!waitForExecution()) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("断点处执行已停止")},
                {QStringLiteral("label"), name}};
    }
    log(QStringLiteral("断点继续: ") + name);
    return {{QStringLiteral("ok"), true}, {QStringLiteral("paused"), true},
            {QStringLiteral("label"), name}};
}

void ScriptApi::delay(int ms)
{
    // 延时按小片段执行，并在每个片段后响应全局暂停或停止。
    if (ms <= 0) return;
    if (ms > 5000) {
        log("警告: delay 超过 5 秒被限制为 5 秒");
        ms = 5000;
    }
    int remaining = ms;
    while (remaining > 0) {
        if (!beginControlledAction(QStringLiteral("delay")))
            return;

        const int slice = qMin(remaining, 20);
        QThread::msleep(slice);
        remaining -= slice;
        QCoreApplication::processEvents(QEventLoop::AllEvents, 10);
        const int mode = controllerMode();
        const bool pauseRequested = m_executionController
                && (mode == ExecutionController::Pausing
                    || mode == ExecutionController::Paused);
        completeControlledAction();

        if (pauseRequested && !waitForExecution())
            return;
    }
}

void ScriptApi::debugHook(int line, int column)
{
    if (m_engine)
        m_engine->debugHook(line, column);
}

void ScriptApi::debugEnter()
{
    if (m_engine)
        m_engine->debugEnter();
}

void ScriptApi::debugLeave()
{
    if (m_engine)
        m_engine->debugLeave();
}

void ScriptApi::debugBind(const QString &name, const QJSValue &reader,
                          const QJSValue &writer)
{
    if (m_engine)
        m_engine->debugBind(name, reader, writer);
}
