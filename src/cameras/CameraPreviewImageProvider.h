#ifndef CAMERAPREVIEWIMAGEPROVIDER_H
#define CAMERAPREVIEWIMAGEPROVIDER_H

#include <QHash>
#include <QImage>
#include <QMutex>
#include <QQuickImageProvider>

// QML 预览帧提供器：image://camera-preview/<相机名>?v=<序号>
class CameraPreviewImageProvider : public QQuickImageProvider
{
public:
    CameraPreviewImageProvider();

    // 进程内共享实例：main 在加载 QML 前注册给引擎，CameraManager 复用。
    static CameraPreviewImageProvider *sharedInstance();
    static void setSharedInstance(CameraPreviewImageProvider *provider);

    QImage requestImage(const QString &id, QSize *size,
                        const QSize &requestedSize) override;
    void setFrame(const QString &name, const QImage &image);
    void clear(const QString &name);

private:
    QMutex m_mutex;
    QHash<QString, QImage> m_frames;
};

// 供 main.cpp / 测试使用：创建并注册一个共享 provider。
CameraPreviewImageProvider *createSharedCameraPreviewProvider();

#endif // CAMERAPREVIEWIMAGEPROVIDER_H
