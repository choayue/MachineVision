#ifndef SIMULATEDCAMERA_H
#define SIMULATEDCAMERA_H

// SimulatedCamera - deterministic test-pattern camera.
// 提供测试相机契约，不依赖连接管理域的 AbstractConnection。

#include <QImage>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariant>
#include <QVariantMap>

class SimulatedCamera : public QObject
{
    Q_OBJECT

    Q_PROPERTY(QString name READ name NOTIFY nameChanged)
    Q_PROPERTY(bool connected READ connected NOTIFY connectedChanged)
    Q_PROPERTY(QString statusText READ statusText NOTIFY statusTextChanged)
    Q_PROPERTY(QString connectionType READ connectionType CONSTANT)
    // width: 相机采集图像的宽度（像素）
    Q_PROPERTY(int width READ width NOTIFY dimensionsChanged)
    // height: 相机采集图像的高度（像素）
    Q_PROPERTY(int height READ height NOTIFY dimensionsChanged)
    // imagePath: 当前采集图像保存的临时文件路径，图像更新时发出通知
    Q_PROPERTY(QString imagePath READ imagePath NOTIFY imagePathChanged)

public:
    // 构造函数，初始化相机连接对象，默认状态为未连接
    explicit SimulatedCamera(QObject *parent = nullptr);

    Q_INVOKABLE QString name() const;
    void setName(const QString &name);

    // 返回相机图像宽度
    int width() const;
    // 返回相机图像高度
    int height() const;
    // 返回当前采集图像的文件路径
    QString imagePath() const;

    // 返回连接状态（已连接/未连接）
    bool connected() const;
    // 返回当前连接状态的文本描述
    QString statusText() const;
    // 返回连接类型标识字符串
    QString connectionType() const;
    // 建立相机连接
    Q_INVOKABLE void connect();
    // 断开相机连接
    Q_INVOKABLE void disconnect();

    // 执行一次图像采集，返回包含采集结果的 QVariant
    Q_INVOKABLE QVariant capture();
    Q_INVOKABLE QVariant grabFrame();
    // 应用创建时配置，不要求相机已经连接
    void setConfig(const QVariantMap &config);
    // 返回当前曝光、增益、ROI 等参数
    Q_INVOKABLE QVariantMap parameterValues() const;
    Q_INVOKABLE QVariantMap parameterSchema() const;
    // 合并并应用一组参数，返回 { ok, error, values }
    Q_INVOKABLE QVariantMap applyParameters(const QVariantMap &parameters);

    Q_INVOKABLE void setApplyDelayMs(int delayMs);
    Q_INVOKABLE void setApplyResponseFilter(const QStringList &keys);
    Q_INVOKABLE void setRuntimeParameter(const QString &key, const QVariant &value);
    Q_INVOKABLE void setParameterSchemaOverride(const QVariantMap &schema);
    Q_INVOKABLE void clearParameterSchemaOverride();
    Q_INVOKABLE void setParameterSchemaOverrideOnNextApply(
        const QVariantMap &schema);
    void setParameterSchemaEnabled(bool enabled);

signals:
    void nameChanged();
    void connectedChanged();
    void statusTextChanged();
    // 当采集图像路径发生变化时发出此信号
    void imagePathChanged();
    void dimensionsChanged();
    void parametersChanged();

private:
    // 生成测试图案图像（用于无实际相机时的模拟采集）
    QImage generateTestPattern() const;
    // 将图像保存到临时文件，返回文件路径
    QString saveImageToTempFile(const QImage &img);
    // 设置当前连接状态的文本描述
    void setStatusText(const QString &text);

    QString m_name;
    int m_width{320};
    int m_height{240};
    int m_offsetX{0};
    int m_offsetY{0};
    double m_exposureTimeUs{5000.0};
    double m_gain{0.0};
    double m_frameRate{30.0};
    int m_captureTimeoutMs{1000};
    int m_captureDelayMs{0};
    QString m_pixelFormat{QStringLiteral("RGB8")};
    QString m_triggerSource;
    QVariantMap m_extraParameters;
    QStringList m_applyResponseFilter;
    int m_applyDelayMs{0};
    bool m_parameterSchemaEnabled{true};
    QVariantMap m_parameterSchemaOverride;
    bool m_hasParameterSchemaOverride{false};
    QVariantMap m_nextApplySchemaOverride;
    bool m_hasNextApplySchemaOverride{false};
    bool m_connected{false};
    QString m_statusText{QStringLiteral("未连接")};
    QString m_imagePath;
};

#endif // SIMULATEDCAMERA_H
