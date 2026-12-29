#include "CameraPreviewImageProvider.h"

#include <QUrl>

namespace {
CameraPreviewImageProvider *g_sharedProvider = nullptr;
}

CameraPreviewImageProvider::CameraPreviewImageProvider()
    : QQuickImageProvider(QQuickImageProvider::Image)
{
}

CameraPreviewImageProvider *CameraPreviewImageProvider::sharedInstance()
{
    return g_sharedProvider;
}

void CameraPreviewImageProvider::setSharedInstance(CameraPreviewImageProvider *provider)
{
    g_sharedProvider = provider;
}

CameraPreviewImageProvider *createSharedCameraPreviewProvider()
{
    auto *provider = new CameraPreviewImageProvider;
    g_sharedProvider = provider;
    return provider;
}

QImage CameraPreviewImageProvider::requestImage(const QString &id, QSize *size,
                                                const QSize &requestedSize)
{
    const QString key = QUrl::fromPercentEncoding(id.section(QLatin1Char('?'), 0, 0).toUtf8());
    QMutexLocker locker(&m_mutex);
    QImage image = m_frames.value(key);
    if (image.isNull())
        return {};

    if (size)
        *size = image.size();
    if (requestedSize.isValid() && requestedSize != image.size())
        image = image.scaled(requestedSize, Qt::KeepAspectRatio,
                             Qt::SmoothTransformation);
    return image;
}

void CameraPreviewImageProvider::setFrame(const QString &name, const QImage &image)
{
    QMutexLocker locker(&m_mutex);
    m_frames.insert(name, image);
}

void CameraPreviewImageProvider::clear(const QString &name)
{
    QMutexLocker locker(&m_mutex);
    m_frames.remove(name);
}
