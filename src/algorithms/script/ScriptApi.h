// ScriptApi.h
// 脚本 API 桥接类，为算法脚本引擎提供调用 C++ 功能的标准接口。
// 封装了算法调用、连接管理、结果存取、相机控制和工具方法等核心能力，
// 使得 JS/脚本层可以通过此类安全地访问 CPP 层的业务逻辑。

#ifndef SCRIPTAPI_H
#define SCRIPTAPI_H

#include <QObject>
#include <memory>
#include <QJSValue>
#include <QVariantList>
#include <QVariantMap>
#include "logging/Logger.h"

class AlgorithmScriptEngine;
class ExecutionController;
class MotionManager;

class TempImageCache;

class ScriptApi : public QObject
{
    Q_OBJECT

public:
    // 构造函数
    explicit ScriptApi(QObject *parent = nullptr);
    // 析构函数（定义在 cpp，保证 TempImageCache 是完整类型）
    ~ScriptApi() override;

    // 设置连接管理器，用于读写寄存器和查询连接状态
    void setConnectionMgr(QObject *mgr);
    // 设置相机管理器，用于创建、查询和采集相机
    void setCameraManager(QObject *mgr);
    // 设置算法管理器，用于调用已注册的算法处理函数
    void setAlgorithmManager(QObject *mgr);
    // 设置日志记录器，用于脚本中输出日志
    void setLogger(Logger *logger);
    // 设置日志前缀，用于区分不同脚本的输出
    void setLogPrefix(const QString &prefix);
    // 设置所属的算法脚本引擎，用于结果回调和状态同步
    void setEngine(AlgorithmScriptEngine *engine);
    // 设置全局执行控制器，所有硬件动作都通过它进行暂停门控
    void setExecutionController(ExecutionController *controller);
    // 设置 PostgreSQL 生产数据存储对象
    void setProductionStore(QObject *store);
    // 设置运动管理器，供状态机动作执行回零和点位运动
    void setMotionManager(MotionManager *manager);
    // 设置平面标定管理器，供脚本把像素坐标换算为机械坐标
    void setCalibrationManager(QObject *manager);
    // 设置状态机运行器：脚本用 raiseEvent() 推进状态机迁移
    void setStateMachineRunner(QObject *runner);
    // 设置当前物料检测结果存储：脚本 addInspectionItem() 写入运行页表格
    void setInspectionResultStore(QObject *store);
    // 状态机空跑：保留运动/IO/流程脚本，只跳过相机采集与算法执行
    void setDryRun(bool dryRun);
    bool dryRun() const { return m_dryRun; }
    // production 为默认生产模式；debug 才允许脚本显式使用样图/离线图；
    // dryRun 优先于 operationMode，只执行流程动作。
    void setOperationMode(const QString &mode);
    QString operationMode() const { return m_operationMode; }
    QString effectiveOperationMode() const;
    // 离线复测：硬拒绝设备、通信、状态机和生产写入，只允许本地图像与视觉工具
    void setOfflineMode(bool offlineMode);
    bool offlineMode() const { return m_offlineMode; }
    Q_INVOKABLE QVariantMap offlineGuardReport() const;
    Q_INVOKABLE QVariantMap offlineBlockedResult(const QString &operation);
    Q_INVOKABLE void clearOfflineGuardReport();

public slots:
    // -- 核心算法调用 --
    // 调用指定名称的算法处理函数，传入 input 参数，返回处理结果
    QVariantMap callProcess(const QString &algoName, const QVariantMap &input);
    // 获取所有已注册算法的名称列表
    QStringList algorithmNames() const;
    // 获取所有已注册算法的类型列表
    QStringList algorithmTypes() const;
    // 按类型创建算法；插件类型由 AlgorithmManager 自动路由到算法插件。
    QVariantMap createAlgorithm(const QString &name, const QString &type,
                                const QVariantMap &config = {});
    bool removeAlgorithm(const QString &name);

    // -- 连接查询 --
    // 从指定连接的从站读取连续多个寄存器的值
    QVariantList readRegs(const QString &connName, int addr, int count);
    // 向指定连接的从站写入单个寄存器的值
    void writeReg(const QString &connName, int addr, int value);
    // 向指定连接的从站批量写入多个寄存器的值
    void writeRegs(const QString &connName, int addr, const QVariantList &values);
    // 查询指定连接是否已建立连接
    bool isConnected(const QString &connName);
    // 获取指定连接的状态文本描述
    QString connStatus(const QString &connName);
    // 获取所有已注册的连接名称列表
    QStringList connectionNames() const;
    // 向状态机投递一个事件（脚本用于串联多状态流程）
    bool raiseEvent(const QString &event);
    // 通用连接文本发送：支持 TCP / UDP / WebSocket / 串口（自定义协议设备）
    bool sendText(const QString &connName, const QString &text);
    // 读取并清空通用连接的接收缓存（UTF-8）
    QString receiveText(const QString &connName);
    // OPC UA / EtherNet-IP / MQTT 脚本入口
    // 运行数据表格：追加检测项 / 清空当前物料结果
    void addInspectionItem(const QString &name, const QVariant &value,
                           const QString &unit, bool ok);
    void clearInspectionItems();
    QVariant readNode(const QString &connName, const QString &nodeId);
    bool writeNode(const QString &connName, const QString &nodeId, const QVariant &value);
    QVariant plcReadTag(const QString &connName, const QString &tagName,
                        const QString &dataType = QStringLiteral("auto"));
    bool plcWriteTag(const QString &connName, const QString &tagName,
                     const QVariant &value);
    bool mqttPublish(const QString &connName, const QString &topic,
                     const QString &payload);
    // HTTP/JSON：在脚本工作线程内等待响应，供 MES/WMS/REST API 使用。
    QVariantMap httpRequest(const QString &connName, const QString &method,
                            const QString &path, const QString &body = {},
                            int timeoutMs = -1,
                            const QVariantMap &headers = {});
    QVariantMap httpGet(const QString &connName, const QString &path,
                        int timeoutMs = -1);
    QVariantMap httpPostJson(const QString &connName, const QString &path,
                             const QString &jsonBody, int timeoutMs = -1,
                             const QVariantMap &headers = {});
    // 网络 AI 推理：把图像编码后 POST 给外部推理服务，解析 JSON 结果。
    // 本软件只做客户端，不内嵌任何推理运行时；options 见实现注释。
    QVariantMap aiInfer(const QString &connName, const QJSValue &image,
                        const QVariantMap &options = {});

    // -- 结果存取 --
    // 保存一个键值对结果，供脚本后续使用
    void setResult(const QString &key, const QVariant &value);
    // 根据键名获取之前保存的结果
    QVariant getResult(const QString &key) const;
    // 清除所有已保存的结果
    void clearResults();

    // -- 相机 / 图像 --
    // 触发指定相机拍照并返回图像数据
    QVariantMap capture(const QString &cameraName);
    // 拍照前临时应用曝光/增益等参数；不要求调用者拥有 camera.configure 权限
    QVariantMap captureWithParams(const QString &cameraName,
                                  const QVariantMap &parameters);
    // 将处理后的像素数据显示到界面
    void showResult(const QJSValue &pixelData);
    // 设置判定结果（如 OK/NG）
    void setVerdict(const QString &v);
    // 把一条状态消息显示到底部状态栏（脚本报告结果，如"灰度均值: 123.4"）
    Q_INVOKABLE void setStatus(const QString &message);
    // 写入一条生产检测记录到 PostgreSQL
    bool recordProduction(const QVariantMap &record);

    // -- 运动控制 --
    QVariantMap homeAll();
    QVariantMap homeAxis(const QString &axisId);
    QVariantMap moveToPoint(const QString &pointId);
    QVariantMap moveAxes(const QVariantMap &positions);
    QVariantMap stopMotion();
    QVariantMap motionPositions() const;

    // -- 视觉参数 --
    // 生成 ROI / 卡尺参数对象，可直接作为算法输入的视觉参数。
    QVariantMap roi(double x, double y, double width, double height) const;
    QVariantMap lineCaliper(double x1, double y1, double x2, double y2,
                            double width) const;
    QVariantMap circleCaliper(double cx, double cy, double innerRadius,
                              double outerRadius, double width) const;
    // 内置基础视觉工具，image 使用 capture()/captureWithParams() 返回的图像对象。
    QVariantMap grayStats(const QJSValue &image, const QVariantMap &roi) const;
    // 颜色统计：ROI 内 RGB 三通道与灰度的均值/极值/标准差。
    QVariantMap colorStats(const QJSValue &image, const QVariantMap &roi) const;
    // 直方图：channel 为 gray/r/g/b；返回 256 级 bins、峰值和 1%/99% 分位值。
    QVariantMap histogram(const QJSValue &image, const QVariantMap &roi,
                          const QString &channel = QStringLiteral("gray")) const;
    // Otsu 自动阈值：返回最佳阈值，可直接传给 findBlobs 的 threshold 参数。
    QVariantMap otsuThreshold(const QJSValue &image, const QVariantMap &roi) const;
    QVariantMap findBlobs(const QJSValue &image, const QVariantMap &roi,
                          int threshold, bool invert, int minArea,
                          int maxArea) const;
    // 二值处理链：阈值化 → 形态学去噪 → 二值连通域分析。
    QVariantMap thresholdImage(const QJSValue &image, const QVariantMap &roi,
                               int threshold, bool invert = false) const;
    QVariantMap morphology(const QJSValue &image, const QString &operation,
                           int kernelSize = 3,
                           const QVariantMap &roi = {}) const;
    QVariantMap findBlobsBinary(const QJSValue &image, const QVariantMap &roi,
                                int minArea = 1, int maxArea = 0) const;
    QVariantMap findLine(const QJSValue &image, const QVariantMap &caliper,
                         int gradientThreshold = 20) const;
    QVariantMap findCircle(const QJSValue &image, const QVariantMap &caliper,
                           int gradientThreshold = 20) const;
    // 模板匹配：createTemplate 可从 ROI 创建并可保存；matchTemplate 返回最佳位置和 NCC 分数。
    QVariantMap createTemplate(const QJSValue &image, const QVariantMap &roi,
                               const QString &name) const;
    QVariantMap loadTemplate(const QString &name) const;
    QVariantMap matchTemplate(const QJSValue &image, const QJSValue &templateValue,
                              const QVariantMap &searchRoi, double threshold) const;
    // 黄金图对比：reference/current 可为图像对象或本地图片路径；返回差异统计与
    // pass 判定（changedRatio <= maxChangedRatio），并把差异可视化设为结果图。
    QVariantMap compareImages(const QJSValue &reference, const QJSValue &current,
                              const QVariantMap &roi, int tolerance = 20,
                              double maxChangedRatio = 0.01);
    // 一维/二维码识别：返回所有命中结果；formats 可为 "Any" 或
    // "QRCode,DataMatrix,Code128" 这类 ZXing 格式列表。
    QVariantMap decodeBarcodes(const QJSValue &image, const QVariantMap &roi,
                               const QVariant &formats) const;
    // 只返回第一个最可信的识别结果，适合扫码工位。
    QVariantMap decodeBarcode(const QJSValue &image, const QVariantMap &roi,
                              const QVariant &formats) const;
    // OCR：识别 ROI 内文字，options 支持 lang、psm、whitelist。
    QVariantMap recognizeText(const QJSValue &image, const QVariantMap &roi,
                              const QVariantMap &options) const;
    // 在图像上绘制线/圆/矩形/十字/文字并显示为结果图。
    QVariantMap showOverlay(const QJSValue &image, const QVariantList &primitives);
    // 离线图像：加载本地图片、列出目录内图片，供无相机批处理和回放。
    QVariantMap loadImage(const QString &path) const;
    QStringList listImages(const QString &directory) const;
    // 把脚本图像对象编码为 base64（png/jpeg），供网络传输给外部 AI/MES 服务。
    QVariantMap imageToBase64(const QJSValue &image, const QString &format = QStringLiteral("jpeg"),
                              int quality = 90) const;

    // -- 标定 --
    // 按相机查询像素坐标对应的机械坐标（mm）
    QVariantMap pixelToMachine(const QString &cameraName, double pixelX, double pixelY) const;
    // 按标定名直接换算像素坐标：脚本可显式指定用哪个标定，而不依赖"当前标定"
    QVariantMap mapPixel(const QString &profileName, double pixelX, double pixelY) const;
    // 带 R 轴的 12 点标定：按角度查询像素对应的机械坐标
    QVariantMap pixelToMachineWithAngle(const QString &cameraName, double pixelX,
                                        double pixelY, double angleDegrees) const;
    // 查询相机当前使用的标定信息
    QVariantMap calibrationInfo(const QString &cameraName) const;

    // -- 工具 --
    // 在日志中输出一条消息
    void log(const QString &msg);
    // 获取当前时间戳（毫秒）
    qint64 now() const;
    // 在脚本中请求执行控制器暂停，操作员继续后返回。
    QVariantMap breakpoint(const QString &label);
    // 阻塞延迟指定毫秒数
    void delay(int ms);
    // 源码调试内部钩子，只由 DebugInstrumenter 生成的脚本调用。
    Q_INVOKABLE void debugHook(int line, int column);
    Q_INVOKABLE void debugEnter();
    Q_INVOKABLE void debugLeave();
    Q_INVOKABLE void debugBind(const QString &name, const QJSValue &reader,
                               const QJSValue &writer);

private:
    // 根据名称查找对应的连接对象
    QObject* findConnection(const QString &name) const;
    // 根据名称查找对应的相机对象
    QObject* findCamera(const QString &name) const;
    // 根据名称查找相机的后台 I/O 工作对象
    QObject* findCameraWorker(const QString &name) const;
    // 根据名称查找对应的算法对象
    QObject* findAlgorithm(const QString &name) const;
    // 在全局执行许可内声明一个可暂停动作
    bool beginControlledAction(const QString &actionName);
    // 结束当前可暂停动作；暂停请求会在该安全边界生效
    void completeControlledAction();
    // 工作线程轮询执行器，避免用阻塞调用占住 UI 线程
    bool waitForExecution();
    bool controllerCanExecute() const;
    int controllerMode() const;
    QString controllerCurrentAction() const;
    bool cancellationRequested() const;
    QVariantMap captureFailure(const QString &cameraName,
                               const QString &error) const;
    QVariantMap runMotionAction(const QString &action, const QVariant &target,
                                const QString &description);
    QVariantMap captureInternal(const QString &cameraName,
                                const QVariantMap &parameters);
    QVariantMap dryRunImage() const;
    bool rejectOffline(const QString &operation);
    QVariantMap offlineRejection(const QString &operation) const;
    void noteOfflinePermitted(const QString &operation) const;

    // 连接管理器指针
    QObject *m_connMgr{nullptr};
    // 相机管理器指针
    QObject *m_cameraMgr{nullptr};
    // 算法管理器指针
    QObject *m_algoMgr{nullptr};
    // 日志记录器指针
    Logger *m_logger{nullptr};
    // 所属的算法脚本引擎指针
    AlgorithmScriptEngine *m_engine{nullptr};
    // 全局执行控制器
    ExecutionController *m_executionController{nullptr};
    // PostgreSQL 生产数据存储对象
    QObject *m_productionStore{nullptr};
    // 运动管理器
    MotionManager *m_motionManager{nullptr};
    QObject *m_calibrationManager{nullptr};
    QObject *m_stateMachineRunner{nullptr};
    QObject *m_inspectionResultStore{nullptr};
    // 当前脚本动作声明的名称
    QString m_claimedAction;
    // 日志前缀字符串
    QString m_logPrefix;
    // 脚本内存储的键值对结果集
    QVariantMap m_results;
    // 结果图像缓存：只保留最近若干张临时图，避免长期运行塞满磁盘
    std::unique_ptr<TempImageCache> m_resultCache;
    bool m_dryRun{false};
    QString m_operationMode{QStringLiteral("production")};
    bool m_offlineMode{false};
    QVariantList m_offlineBlockedOperations;
    mutable int m_offlinePermittedCount{0};
};

#endif // SCRIPTAPI_H
