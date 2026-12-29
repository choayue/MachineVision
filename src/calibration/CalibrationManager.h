#ifndef CALIBRATIONMANAGER_H
#define CALIBRATIONMANAGER_H

#include <QObject>
#include <QImage>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

// 暴露给标定特征脚本的图像访问对象：脚本可用 image.findBlobs(...) 找圆心/点，
// 也可用 image.gray(x,y) 自行实现边缘交点等特征算法。
class CalibrationImageApi : public QObject
{
    Q_OBJECT
public:
    explicit CalibrationImageApi(const QImage &image, QObject *parent = nullptr);

    Q_INVOKABLE int width() const { return m_image.width(); }
    Q_INVOKABLE int height() const { return m_image.height(); }
    Q_INVOKABLE int gray(int x, int y) const;
    Q_INVOKABLE QVariantList findBlobs(int threshold, int minArea, int maxArea,
                                       bool invert = false) const;

private:
    QImage m_image;
};

// 平面视觉标定：用同一点的像素坐标与机械坐标拟合仿射/单应变换，
// 把图像坐标换算成毫米坐标。标定结果按相机保存，并随整机配方序列化。
class CalibrationManager : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QVariantList profiles READ profiles NOTIFY profilesChanged)
    Q_PROPERTY(QVariantMap imageMappings READ imageMappings NOTIFY imageMappingsChanged)
    Q_PROPERTY(QString activeProfile READ activeProfile NOTIFY activeProfileChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)
    Q_PROPERTY(QString configurationPath READ configurationPath CONSTANT)
    Q_PROPERTY(QVariantList verificationRecords READ verificationRecords
               NOTIFY verificationRecordsChanged)
    Q_PROPERTY(QVariantMap deviceStates READ deviceStates NOTIFY deviceStatesChanged)

public:
    explicit CalibrationManager(QObject *parent = nullptr);

    QVariantList profiles() const { return m_profiles; }
    QVariantMap imageMappings() const { return m_imageMappings; }
    QString activeProfile() const { return m_activeProfile; }
    QString lastError() const { return m_lastError; }
    QString configurationPath() const;
    QVariantList verificationRecords() const { return m_verificationRecords; }
    QVariantMap deviceStates() const { return m_deviceStates; }

    Q_INVOKABLE bool loadConfiguration();
    Q_INVOKABLE QVariantMap fit(const QVariantList &points) const;
    Q_INVOKABLE bool saveProfile(const QString &name, const QString &cameraName,
                                 const QVariantList &points,
                                 int imageWidth, int imageHeight);
    Q_INVOKABLE bool saveProfileForMode(const QString &name, const QString &cameraName,
                                        const QVariantList &points,
                                        int imageWidth, int imageHeight,
                                        const QString &calibrationType);
    Q_INVOKABLE bool saveProfileForModeWithMapping(const QString &name,
                                                   const QString &cameraName,
                                                   const QVariantList &points,
                                                   int imageWidth, int imageHeight,
                                                   const QString &calibrationType,
                                                   const QVariantMap &axisMapping);
    Q_INVOKABLE bool saveProfileForDevice(const QString &name,
                                          const QString &cameraName,
                                          const QVariantList &points,
                                          int imageWidth, int imageHeight,
                                          const QVariantMap &deviceState,
                                          const QString &calibrationType =
                                              QStringLiteral("auto"),
                                          const QVariantMap &axisMapping = {});
    Q_INVOKABLE bool removeProfile(const QString &name);
    Q_INVOKABLE bool setActiveProfile(const QString &name);
    Q_INVOKABLE QVariantMap profile(const QString &name) const;
    Q_INVOKABLE QVariantMap profileForCamera(const QString &cameraName) const;
    Q_INVOKABLE QVariantMap mapPixel(const QString &profileName, double pixelX,
                                     double pixelY) const;
    Q_INVOKABLE QVariantMap mapPixelForCamera(const QString &cameraName, double pixelX,
                                              double pixelY) const;
    Q_INVOKABLE QVariantMap validateProfileForDevice(
        const QString &name, const QVariantMap &deviceState = {}) const;
    Q_INVOKABLE QVariantMap validateCameraForDevice(
        const QString &cameraName, const QVariantMap &deviceState = {}) const;
    Q_INVOKABLE QVariantMap updateCameraDeviceState(const QString &cameraName,
                                                    const QVariantMap &deviceState);
    Q_INVOKABLE QVariantMap recordProfileVerification(
        const QString &name, double error, bool accepted,
        const QString &operatorName, const QString &note,
        const QVariantMap &deviceState = {});
    Q_INVOKABLE QVariantList verificationHistory(const QString &name) const;
    Q_INVOKABLE QVariantMap productionStamp(const QString &cameraName) const;
    // 汇总一组相机的标定生产就绪状态，供开工门禁与生产记录盖章共用。
    Q_INVOKABLE QVariantMap productionReadiness(
        const QStringList &cameraNames, bool requireAllCalibrated = true) const;
    Q_INVOKABLE QVariantMap mapPixelWithAngle(const QString &profileName, double pixelX,
                                              double pixelY, double angleDegrees) const;
    Q_INVOKABLE QVariantMap imageMapping(const QString &imagePath) const;
    Q_INVOKABLE bool setImageMappingEnabled(const QString &imagePath, bool enabled);
    Q_INVOKABLE bool selectImageMappingProfile(const QString &imagePath,
                                               const QString &profileName);
    Q_INVOKABLE QVariantMap selectImageMappingFile(const QString &imagePath,
                                                   const QString &filePath);
    Q_INVOKABLE bool clearImageMapping(const QString &imagePath);
    Q_INVOKABLE QVariantMap mapImagePixel(const QString &imagePath, double pixelX,
                                          double pixelY) const;
    Q_INVOKABLE QVariantMap fitForMode(const QVariantList &points,
                                       const QString &calibrationType) const;
    Q_INVOKABLE QVariantMap runFeatureScript(const QString &imagePath,
                                             const QString &script) const;
    // 异步版本：大图 + 脚本扫描不再阻塞 GUI 线程，完成后发信号
    Q_INVOKABLE quint64 runFeatureScriptAsync(const QString &imagePath,
                                              const QString &script);
    Q_INVOKABLE QVariantMap configuration() const;
    Q_INVOKABLE bool applyConfiguration(const QVariantMap &configuration);

signals:
    void profilesChanged();
    void imageMappingsChanged();
    void activeProfileChanged();
    void lastErrorChanged();
    void verificationRecordsChanged();
    void deviceStatesChanged();
    void featureScriptFinished(quint64 requestId, bool ok, const QString &error,
                               const QVariantList &points);

private:
    static QVariantMap runFeatureScriptBlocking(const QString &imagePath,
                                                const QString &script);
    QVariantMap imageMappingState(const QString &imagePath,
                                  QVariantList *coefficients) const;
    void setProfiles(const QVariantList &profiles);
    void setImageMappings(const QVariantMap &mappings);
    bool commitImageMappings(const QVariantMap &mappings);
    bool commitState(const QVariantList &profiles,
                     const QVariantMap &mappings,
                     const QString &activeProfile);
    bool commitStateSnapshot(const QVariantList &profiles,
                             const QVariantMap &mappings,
                             const QString &activeProfile,
                             const QVariantList &verificationRecords,
                             const QVariantMap &deviceStates);
    void setVerificationRecords(const QVariantList &records);
    void setDeviceStates(const QVariantMap &states);
    void setActiveProfileInternal(const QString &name);
    void setLastError(const QString &message);
    bool persist() const;

    QVariantList m_profiles;
    QVariantMap m_imageMappings;
    QString m_activeProfile;
    QString m_lastError;
    QVariantList m_verificationRecords;
    QVariantMap m_deviceStates;
    quint64 m_featureRequestSequence{0};
};

#endif // CALIBRATIONMANAGER_H
