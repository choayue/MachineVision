#ifndef ALGORITHMSCRIPTENGINE_H
#define ALGORITHMSCRIPTENGINE_H

#include <QObject>
#include <QHash>
#include <QMutex>
#include <QSet>
#include <QVariant>
#include <QVariantList>
#include <QWaitCondition>
#include <QJSEngine>
#include "algorithms/script/ScriptApi.h"
#include "algorithms/script/ScriptDebugInstrumenter.h"

#include <atomic>

class QThread;
class GlobalVariableManager;
class ExecutionController;
class MotionManager;

// 算法脚本引擎，封装 QJSEngine 提供 JavaScript 执行环境。
// 用于运行算法脚本，支持与算法管理器、连接管理器、相机管理器和全局变量管理器交互。
class AlgorithmScriptEngine : public QObject
{
    Q_OBJECT
    // 结果图像的 URL，用于展示检测结果图片
    Q_PROPERTY(QString resultImageUrl READ resultImageUrl NOTIFY resultImageUrlChanged)
    // 检测判定结果文本，例如 "OK" 或 "NG"
    Q_PROPERTY(QString verdict READ verdict NOTIFY verdictChanged)
    // 最近一次脚本执行错误，供状态机运行时和界面读取
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)
    // 离线复测引擎，只允许本地图像与视觉工具
    Q_PROPERTY(bool offlineMode READ offlineMode NOTIFY offlineModeChanged)
    // production / debug / dryRun；调试模式允许样图回退，但不写生产统计
    Q_PROPERTY(QString operationMode READ operationMode WRITE setOperationMode
               NOTIFY operationModeChanged)

public:
    // 构造函数
    // @param parent 父对象指针
    explicit AlgorithmScriptEngine(QObject *parent = nullptr);
    // 析构函数，释放 JS 引擎和相关资源
    ~AlgorithmScriptEngine() override;

    // 设置连接管理器，使脚本可以访问设备连接
    void setConnectionMgr(QObject *mgr);
    // 设置相机管理器，使脚本可以访问相机实例
    void setCameraManager(QObject *mgr);
    // 设置算法管理器，使脚本可以访问其他算法
    void setAlgorithmManager(QObject *mgr);
    // 设置全局变量管理器，使脚本可以读写全局变量
    void setGlobalVariableManager(GlobalVariableManager *mgr);
    // 设置日志记录器，用于脚本的日志输出
    void setLogger(QObject *logger);
    // 设置全局执行控制器，供脚本硬件动作检查暂停状态
    void setExecutionController(ExecutionController *controller);
    // 设置 PostgreSQL 生产数据存储对象
    void setProductionStore(QObject *store);
    // 设置运动管理器
    void setMotionManager(MotionManager *manager);
    // 设置平面标定管理器
    void setCalibrationManager(QObject *manager);
    // 设置状态机运行器（脚本 raiseEvent 使用）
    void setStateMachineRunner(QObject *runner);
    // 设置当前物料检测结果存储
    void setInspectionResultStore(QObject *store);
    // 状态机动作专用：空跑时跳过相机与算法，运动/IO 不受影响
    Q_INVOKABLE void setDryRun(bool dryRun);
    Q_INVOKABLE bool dryRun() const;
    Q_INVOKABLE void setOperationMode(const QString &mode);
    Q_INVOKABLE QString operationMode() const { return m_operationMode; }
    Q_INVOKABLE void setOfflineMode(bool offlineMode);
    Q_INVOKABLE bool offlineMode() const;
    Q_INVOKABLE QVariantMap offlineGuardReport() const;
    Q_INVOKABLE void clearOfflineGuardReport();

    // 设置日志输出前缀（可在 QML 中调用）
    Q_INVOKABLE void setLogPrefix(const QString &prefix);

    // 执行 JavaScript 代码并返回结果（可在 QML 中调用）
    // @param code 要执行的 JavaScript 代码
    // @return 执行结果
    Q_INVOKABLE QVariant evaluate(const QString &code);
    // 在临时上下文中执行代码；上下文会作为 machine 对象以及同名全局变量注入
    Q_INVOKABLE QVariant evaluateWithContext(const QString &code,
                                              const QVariantMap &context);
    // 执行窗口脚本并携带本次调用的关联信息；普通执行信号仍照常发出。
    Q_INVOKABLE QVariant evaluateWithContextAndCorrelation(
        const QString &code, const QVariantMap &context,
        const QVariantMap &correlation);
    // 源码级调试执行：插桩后在首个可执行语句暂停，并响应断点/单步命令。
    Q_INVOKABLE QVariant evaluateWithDebug(const QString &code,
                                            const QVariantMap &context,
                                            const QVariantList &breakpoints);
    // 更新本次调试会话的行断点（原始 1-based 行号）。
    Q_INVOKABLE void setDebugBreakpoints(const QVariantList &lines);
    Q_INVOKABLE void debugContinue();
    Q_INVOKABLE void debugStepInto();
    Q_INVOKABLE void debugStepOver();
    Q_INVOKABLE void debugStepOut();
    Q_INVOKABLE void debugPause();
    // 暂停时修改变量，值使用 JSON 文本；仅影响当前执行。
    Q_INVOKABLE void debugSetVariable(const QString &name,
                                      const QString &jsonText);
    bool debugSessionActive() const;
    // 以下钩子由 ScriptApi 在脚本线程内调用。
    void debugEnter();
    void debugLeave();
    void debugHook(int line, int column);
    void debugBind(const QString &name, const QJSValue &reader,
                   const QJSValue &writer);
    // 只编译不执行，用于运行前语法检查。
    Q_INVOKABLE QVariantMap validateScript(const QString &code);
    // 调用脚本中已定义的函数（可在 QML 中调用）
    // @param funcName 函数名称
    // @param args 函数参数列表
    // @return 函数返回值
    Q_INVOKABLE QVariant callFunction(const QString &funcName,
                                      const QVariantList &args);
    // 检查脚本中是否存在指定函数（可在 QML 中调用）
    // @param funcName 函数名称
    // @return 存在返回 true，否则返回 false
    Q_INVOKABLE bool hasFunction(const QString &funcName);
    // 停止当前正在执行的脚本（可在 QML 中调用）
    Q_INVOKABLE void stop();
    // 供状态机后台执行器安全取消旧动作
    Q_INVOKABLE void setEvaluationCancelled(bool cancelled);
    Q_INVOKABLE bool evaluationCancelled() const;

    // 获取结果图像 URL
    QString resultImageUrl() const;
    // 设置结果图像 URL（可在 QML 中调用）
    Q_INVOKABLE void setResultImageUrl(const QString &url);
    // 获取检测判定结果
    QString verdict() const;
    // 设置检测判定结果（可在 QML 中调用）
    Q_INVOKABLE void setVerdict(const QString &v);
    // 获取最近一次脚本错误
    QString lastError() const { return m_lastError; }
    // 把字节数组包装成 JS Uint8Array（capture 像素数据零拷贝桥使用）
    QJSValue newUint8Array(const QByteArray &bytes);
    // 供脚本 API 把 log()/print() 输出送到脚本控制台。
    void publishScriptOutput(const QString &message);
    // 断点命中通知 UI，并在暂停现场刷新变量快照。
    void publishBreakpoint(const QString &label);
    // 返回当前 JS 全局变量的小型可序列化快照。
    Q_INVOKABLE QVariantMap snapshotGlobals();
    // 仅窗口脚本需要自动变量快照；状态机执行引擎关闭以避免遍历动作上下文。
    void setVariableSnapshotEnabled(bool enabled) { m_variableSnapshotEnabled = enabled; }
    // 迁移到脚本工作线程（仅当 JS 引擎尚未创建时允许，避免跨线程 QJSEngine）
    bool prepareForWorkerThread(QThread *thread);
    // 把引擎及其内部 QJSEngine/ScriptApi 一起迁移到指定线程（供状态机 worker 使用）
    Q_INVOKABLE void moveToScriptThread(QObject *threadObject);

signals:
    // 当脚本执行出错时发射，携带错误信息
    void scriptError(const QString &message);
    // 当脚本产生输出时发射，携带输出内容
    void scriptOutput(const QString &message);
    // 一次 evaluate/evaluateWithContext 结束：成功返回结果，失败携带错误。
    void evaluationFinished(bool ok, const QVariant &result, const QString &error,
                            const QString &verdict, const QString &resultImageUrl);
    void evaluationFinishedWithContext(bool ok, const QVariant &result,
                                       const QString &error,
                                       const QString &verdict,
                                       const QString &resultImageUrl,
                                       const QVariantMap &correlation);
    // 一次脚本执行中每个全局 API 的耗时剖面；在 evaluationFinished 之前发射。
    void profileReady(const QVariantList &profile);
    void variablesSnapshotReady(const QVariantMap &variables);
    void validationFinished(const QVariantMap &result);
    void breakpointHit(const QString &label);
    void debugPaused(int line, int column, int depth, const QString &reason,
                     const QVariantMap &variables);
    void debugResumed(const QString &mode);
    void debugVariableEdited(const QString &name, bool ok, const QString &error,
                             const QVariantMap &variables);
    // 当结果图像 URL 变更时发射
    void resultImageUrlChanged();
    // 当检测判定结果变更时发射
    void verdictChanged();
    // 结果图/判定一起变化：供跨线程镜像，参数化避免接收端读引擎属性
    void resultChanged(const QString &imageUrl, const QString &verdict);
    // 当脚本错误状态变更时发射
    void lastErrorChanged();
    void offlineModeChanged();
    void operationModeChanged();

private:
    // 懒加载 JS 引擎：只有真正执行/调用脚本时才创建 QJSEngine
    QJSEngine *ensureEngine();
    // 清除上一次停止遗留的取消/中断标志，使引擎可以再次执行
    void clearInterrupt();
    // 初始化 JS 引擎，注册 ScriptApi 和全局变量
    void setupEngine();
    // 将嵌套 QVariant 容器递归转换为实际的 JS 对象/数组
    QJSValue toScriptValue(const QVariant &value);
    // 注入全局变量，返回本次注入的变量名称
    QStringList injectGlobalVariables();
    // 设置最近一次脚本错误
    void setLastError(const QString &message);
    // 清零/读取当前脚本执行的逐 API 耗时剖面。
    void resetApiProfile();
    QVariantList apiProfileSnapshot() const;
    QVariant evaluateWithContextInternal(const QString &code,
                                         const QVariantMap &context,
                                         const QVariantMap &correlation,
                                         bool correlated);
    enum class DebugStepMode { Continue, StepInto, StepOver, StepOut, Pause };
    struct DebugVariableEdit {
        QString name;
        QVariant value;
        bool isNull = false;
    };
    QString formatScriptError(const QJSValue &error) const;
    QVariantMap debugSnapshot();
    void clearDebugLexicalBindings();
    void resetDebugSessionState();
    int resolveDebugBreakpointLocked(int line) const;
    QString debugModeName(DebugStepMode mode) const;
    void applyDebugVariableEdit(const DebugVariableEdit &edit);
    void requestDebugStep(DebugStepMode mode);
    static bool parseDebugJsonValue(const QString &text, QVariant *value,
                                    bool *isNull, QString *error);
    static bool isSafeDebugIdentifier(const QString &name);
    // JavaScript 引擎实例（懒创建）
    QJSEngine *m_engine{nullptr};
    // Uint8Array 构造函数缓存（每引擎一个）
    QJSValue m_uint8ArrayFactory;
    // 脚本 API 对象，暴露给 JS 的 C++ 接口
    ScriptApi *m_api{nullptr};
    // 全局变量管理器
    GlobalVariableManager *m_globalVarMgr{nullptr};
    // 已注入到 JS 环境中的全局变量名称列表
    QStringList m_injectedVarNames;
    // 结果图像 URL
    QString m_resultImageUrl;
    // 检测判定结果
    QString m_verdict;
    // 最近一次脚本错误
    QString m_lastError;
    // 状态机动作取消标记，可从其他线程写入
    std::atomic_bool m_evaluationCancelled{false};
    bool m_variableSnapshotEnabled{false};
    bool m_offlineMode{false};
    QString m_operationMode{QStringLiteral("production")};
    bool m_debugRunInProgress{false};
    mutable QMutex m_debugMutex;
    QWaitCondition m_debugCondition;
    DebugStepMode m_debugStepMode{DebugStepMode::Continue};
    bool m_debugSessionActive{false};
    bool m_debugPaused{false};
    bool m_debugStopRequested{false};
    bool m_debugPauseRequested{false};
    bool m_debugFirstHookSeen{false};
    int m_debugCallDepth{0};
    int m_debugPauseDepth{0};
    QSet<int> m_debugRequestedBreakpoints;
    QSet<int> m_debugResolvedBreakpoints;
    QSet<int> m_debugHookLines;
    QList<DebugVariableEdit> m_debugPendingEdits;
    QHash<QString, QJSValue> m_debugLexicalReaders;
    QHash<QString, QJSValue> m_debugLexicalWriters;
    ScriptDebugInstrumentation m_debugInstrumentation;
};

#endif // ALGORITHMSCRIPTENGINE_H
