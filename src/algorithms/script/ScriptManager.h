// ScriptManager.h
// 脚本引擎管理器，负责创建、管理和维护多个 AlgorithmScriptEngine 实例。
// 作为 QML 和 C++ 之间的桥梁，管理算法管理器、连接管理器、相机管理器、
// 全局变量管理器和日志记录器等依赖的注入与分发。

#ifndef SCRIPTMANAGER_H
#define SCRIPTMANAGER_H

#include <QObject>
#include <QList>
#include <QSet>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>
#include "algorithms/script/AlgorithmScriptEngine.h"

class GlobalVariableManager;
class Logger;
class ExecutionController;
class MotionManager;

class AlgorithmScriptEngine;
class ScriptEngineView;
class QThread;

class ScriptManager : public QObject
{
    Q_OBJECT
    // 当前管理的脚本引擎数量
    Q_PROPERTY(int count READ count NOTIFY countChanged)
    // 算法管理器对象指针，用于在引擎间共享算法处理能力
    Q_PROPERTY(QObject* algorithmManager READ algorithmManager WRITE setAlgorithmManager
               NOTIFY algorithmManagerChanged)
    // 连接管理器对象指针，用于在引擎间共享设备连接（Modbus、串口等）
    Q_PROPERTY(QObject* connectionMgr READ connectionMgr WRITE setConnectionMgr
               NOTIFY connectionMgrChanged)
    // 相机管理器对象指针，用于在引擎间共享相机生命周期和采集能力
    Q_PROPERTY(QObject* cameraManager READ cameraManager WRITE setCameraManager
               NOTIFY cameraManagerChanged)
    // 全局变量管理器对象指针，用于在引擎间共享全局变量
    Q_PROPERTY(QObject* globalVariableManager READ globalVariableManager
               WRITE setGlobalVariableManager NOTIFY globalVariableManagerChanged)
    // 日志记录器对象指针，用于统一的日志输出
    Q_PROPERTY(QObject* logger READ logger WRITE setLogger NOTIFY loggerChanged)
    // 全局执行控制器，脚本中的硬件动作在暂停时会停在此处等待
    Q_PROPERTY(QObject* executionController READ executionController
               WRITE setExecutionController NOTIFY executionControllerChanged)
    // PostgreSQL 生产数据存储对象
    Q_PROPERTY(QObject* productionStore READ productionStore
               WRITE setProductionStore NOTIFY productionStoreChanged)
    Q_PROPERTY(QObject* motionManager READ motionManager
               WRITE setMotionManager NOTIFY motionManagerChanged)
    Q_PROPERTY(QObject* calibrationManager READ calibrationManager
               WRITE setCalibrationManager NOTIFY calibrationManagerChanged)
    QML_ELEMENT

public:
    // 构造函数
    explicit ScriptManager(QObject *parent = nullptr);
    // 析构函数，释放所有管理的脚本引擎
    ~ScriptManager() override;

    // 返回当前管理的脚本引擎数量
    int count() const { return m_scriptEngines.size(); }

    // 获取当前算法管理器
    QObject* algorithmManager() const { return m_algoMgr; }
    // 设置算法管理器，并同步到所有已有脚本引擎
    void setAlgorithmManager(QObject *mgr);

    // 获取当前连接管理器
    QObject* connectionMgr() const { return m_connectionMgr; }
    // 设置连接管理器，并同步到所有已有脚本引擎
    void setConnectionMgr(QObject *mgr);

    // 获取当前相机管理器
    QObject* cameraManager() const { return m_cameraManager; }
    // 设置相机管理器，并同步到所有已有脚本引擎
    void setCameraManager(QObject *mgr);

    // 获取全局变量管理器
    QObject* globalVariableManager() const;
    // 设置全局变量管理器
    void setGlobalVariableManager(QObject *mgr);

    // 获取日志记录器
    QObject* logger() const;
    // 设置日志记录器，并同步到所有已有脚本引擎
    void setLogger(QObject *mgr);
    // 获取全局执行控制器
    QObject* executionController() const;
    // 设置全局执行控制器，并同步到所有已有脚本引擎
    void setExecutionController(QObject *mgr);
    // 获取 PostgreSQL 生产数据存储对象
    QObject *productionStore() const;
    // 设置 PostgreSQL 生产数据存储，并同步到所有已有脚本引擎
    void setProductionStore(QObject *store);
    // 获取运动管理器
    QObject *motionManager() const;
    // 设置运动管理器，并同步到所有已有脚本引擎
    void setMotionManager(QObject *manager);
    // 获取标定管理器
    QObject *calibrationManager() const { return m_calibrationManager; }
    // 设置标定管理器，并同步到所有已有脚本引擎
    void setCalibrationManager(QObject *manager);
    // 设置状态机运行器，并注入所有脚本引擎（脚本 raiseEvent 使用）
    Q_INVOKABLE void setStateMachineRunner(QObject *runner);
    // 设置当前物料检测结果存储，并注入所有脚本引擎
    Q_INVOKABLE void setInspectionResultStore(QObject *store);

    // 创建一个新的 AlgorithmScriptEngine 实例并返回，自动注入已配置的依赖
    Q_INVOKABLE QObject* createEngine();
    // 创建不占用图像窗口索引的独立执行引擎，供状态机运行时使用
    Q_INVOKABLE QObject* createExecutionEngine();
    // 创建硬隔离的离线复测引擎：保留视觉算法/本地图像，拒绝设备与生产写入
    Q_INVOKABLE QObject* createOfflineEngine();
    // 移除并销毁指定索引位置的脚本引擎
    Q_INVOKABLE void removeEngineAt(int index);
    // 获取指定索引位置的脚本引擎
    Q_INVOKABLE QObject* engineAt(int index) const;
    // 确保脚本引擎数量至少达到 count，不足则自动创建
    Q_INVOKABLE void ensureCount(int count);
    // 部署环境探测：条码/OCR 编译能力、Tesseract 版本、tessdata 目录及语言包。
    Q_INVOKABLE QVariantMap visionEnvironment() const;
    // 为部署核验注册开放能力命名空间；核心 barcode/ocr 字段不可被覆盖。
    Q_INVOKABLE void setRuntimeEnvironmentExtension(
        const QString &name, const QVariantMap &values);
    Q_INVOKABLE void clearRuntimeEnvironmentExtension(const QString &name);
    Q_INVOKABLE QVariantMap runtimeEnvironmentExtensions() const;
    // 主线程只读镜像（结果图/判定/错误），ImageWindow 绑定它而不是工作线程引擎
    Q_INVOKABLE QObject *viewAt(int index) const;
    // 在脚本工作线程异步执行窗口脚本；日志前缀按窗口设置
    Q_INVOKABLE bool runWindowScript(int index, const QString &code);
    // 在脚本工作线程异步执行，并向脚本注入一次性的上下文变量
    Q_INVOKABLE bool runWindowScriptWithContext(int index, const QString &code,
                                                const QVariantMap &context);
    // 在脚本工作线程异步执行，并携带本次调用的关联信息原样返回。
    Q_INVOKABLE bool runWindowScriptWithCorrelation(
        int index, const QString &code, const QVariantMap &context,
        const QVariantMap &correlation);
    // 在脚本工作线程执行源码级调试；首次暂停后可继续、单步或修改运行时变量。
    Q_INVOKABLE bool runWindowScriptWithDebug(
        int index, const QString &code, const QVariantMap &context,
        const QVariantList &breakpoints);
    Q_INVOKABLE void continueWindowScriptDebug(int index);
    Q_INVOKABLE void stepIntoWindowScriptDebug(int index);
    Q_INVOKABLE void stepOverWindowScriptDebug(int index);
    Q_INVOKABLE void stepOutWindowScriptDebug(int index);
    Q_INVOKABLE void pauseWindowScriptDebug(int index);
    Q_INVOKABLE void setWindowScriptDebugBreakpoints(
        int index, const QVariantList &lines);
    Q_INVOKABLE void setWindowScriptDebugVariable(
        int index, const QString &name, const QString &jsonText);
    // 在脚本线程执行语法检查，不执行用户代码。
    Q_INVOKABLE bool validateWindowScript(int index, const QString &code);
    // 在脚本线程执行全局生命周期钩子；钩子不存在时安静跳过。
    Q_INVOKABLE bool runHook(int index, const QString &source,
                             const QString &hookName, const QVariantMap &context);
    // 中断窗口脚本
    Q_INVOKABLE void stopWindowScript(int index);
    // 在 QML 对象树销毁前停止并回收窗口脚本线程，避免析构阶段重入事件循环
    Q_INVOKABLE void shutdownWindowScripts();

signals:
    // 当脚本引擎数量发生变化时发出
    void countChanged();
    // 当算法管理器发生变更时发出
    void algorithmManagerChanged();
    // 当连接管理器发生变更时发出
    void connectionMgrChanged();
    // 当相机管理器发生变更时发出
    void cameraManagerChanged();
    // 当全局变量管理器发生变更时发出
    void globalVariableManagerChanged();
    // 当日志记录器发生变更时发出
    void loggerChanged();
    // 当执行控制器发生变更时发出
    void executionControllerChanged();
    // 当生产数据存储发生变更时发出
    void productionStoreChanged();
    void motionManagerChanged();
    void calibrationManagerChanged();
    // 窗口脚本执行完成；index 为 -1 表示该引擎不在窗口脚本列表中。
    void windowScriptFinished(int index, bool ok, const QVariant &result,
                              const QString &error, const QString &verdict,
                              const QString &resultImageUrl);
    // 带调用关联信息的窗口脚本完成回调；旧 windowScriptFinished 仍照常发出。
    void windowScriptFinishedWithContext(int index, bool ok,
                                         const QVariant &result,
                                         const QString &error,
                                         const QString &verdict,
                                         const QString &resultImageUrl,
                                         const QVariantMap &correlation);
    // 单次脚本执行的逐 API 耗时剖面；先于 windowScriptFinished 发出。
    void windowScriptProfile(int index, const QVariantList &profile);
    // 窗口脚本的实时输出和错误，供脚本控制台显示。
    void windowScriptOutput(int index, const QString &message);
    void windowScriptError(int index, const QString &message);
    // 脚本执行后的全局变量快照。
    void windowScriptVariables(int index, const QVariantMap &variables);
    void windowScriptValidated(int index, const QVariantMap &result);
    void windowScriptBreakpoint(int index, const QString &label);
    void windowScriptDebugPaused(int index, int line, int column, int depth,
                                 const QString &reason,
                                 const QVariantMap &variables);
    void windowScriptDebugResumed(int index, const QString &mode);
    void windowScriptDebugVariableEdited(int index, const QString &name,
                                         bool ok, const QString &error,
                                         const QVariantMap &variables);

private:
    // 统一的引擎构造与依赖注入（createEngine / createExecutionEngine 共用）
    AlgorithmScriptEngine *createEngineInternal(const QString &logPrefix,
                                                bool registerInList,
                                                bool offlineMode = false);
    // 算法管理器
    QObject *m_algoMgr{nullptr};
    // 连接管理器
    QObject *m_connectionMgr{nullptr};
    // 相机管理器
    QObject *m_cameraManager{nullptr};
    // 全局变量管理器
    GlobalVariableManager *m_globalVarMgr{nullptr};
    // 日志记录器
    Logger *m_logger{nullptr};
    // 全局执行控制器
    ExecutionController *m_executionController{nullptr};
    // PostgreSQL 生产数据存储
    QObject *m_productionStore{nullptr};
    MotionManager *m_motionManager{nullptr};
    QObject *m_calibrationManager{nullptr};
    QObject *m_stateMachineRunner{nullptr};
    QObject *m_inspectionResultStore{nullptr};
    // 管理的脚本引擎列表
    QList<AlgorithmScriptEngine *> m_scriptEngines;
    // 与引擎一一对应的主线程镜像
    QList<ScriptEngineView *> m_views;
    // 窗口脚本工作线程（懒创建，所有窗口脚本串行执行）
    QThread *m_windowThread{nullptr};
    QVariantMap m_runtimeEnvironmentExtensions;
    // 创建/获取脚本工作线程
    void ensureWindowThread();
};

#endif // SCRIPTMANAGER_H
