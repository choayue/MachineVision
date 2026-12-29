// ScriptManager.cpp —— 脚本引擎管理器实现
// 负责创建、管理和销毁多个 AlgorithmScriptEngine 实例，统一分配算法管理器、连接管理器、相机管理器、全局变量管理器和日志记录器
#include "ScriptManager.h"
#include "algorithms/script/AlgorithmScriptEngine.h"
#include "algorithms/script/ScriptEngineView.h"
#include "diagnostics/TessdataResolver.h"
#include "execution/ExecutionController.h"
#include "logging/Logger.h"
#include "motion/MotionManager.h"
#include "variables/GlobalVariableManager.h"

#include <QCoreApplication>
#include <QDir>
#include <QEventLoop>
#include <QFileInfo>
#include <QFileInfoList>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMetaType>
#include <QQmlEngine>
#include <QRegularExpression>
#include <QThread>
#include <QTimer>

#ifdef MACHINEVISION_WITH_TESSERACT
#include <tesseract/baseapi.h>
#endif

namespace {
void mergeMissingEnvironmentValues(QVariantMap &target,
                                   const QVariantMap &extension)
{
    for (auto it = extension.cbegin(); it != extension.cend(); ++it) {
        if (!target.contains(it.key())) {
            target.insert(it.key(), it.value());
            continue;
        }
        if (target.value(it.key()).metaType().id() == QMetaType::QVariantMap
                && it.value().metaType().id() == QMetaType::QVariantMap) {
            QVariantMap targetMap = target.value(it.key()).toMap();
            mergeMissingEnvironmentValues(targetMap, it.value().toMap());
            target.insert(it.key(), targetMap);
        }
    }
}
}

ScriptManager::ScriptManager(QObject *parent)
    : QObject(parent)
{
    // 构造函数：初始化 QObject 基类
}

ScriptManager::~ScriptManager()
{
    shutdownWindowScripts();
    QList<AlgorithmScriptEngine *> localEngines;
    for (AlgorithmScriptEngine *engine : std::as_const(m_scriptEngines)) {
        if (engine && engine->thread() == QThread::currentThread())
            localEngines.append(engine);
    }
    m_scriptEngines.clear();
    qDeleteAll(localEngines);
    qDeleteAll(m_views);
    m_views.clear();
}

void ScriptManager::shutdownWindowScripts()
{
    QList<AlgorithmScriptEngine *> workerEngines;
    for (int i = 0; i < m_scriptEngines.size(); ++i) {
        AlgorithmScriptEngine *engine = m_scriptEngines.at(i);
        if (!engine || engine->thread() == QThread::currentThread())
            continue;
        m_scriptEngines[i] = nullptr;
        workerEngines.append(engine);
    }

    for (AlgorithmScriptEngine *engine : std::as_const(workerEngines)) {
        QObject::disconnect(engine, nullptr, this, nullptr);
        engine->stop();
    }

    QThread *thread = m_windowThread;
    if (thread) {
        if (thread->isRunning() && !workerEngines.isEmpty()) {
            // 脚本线程可能正通过 BlockingQueuedConnection 等主线程。用独立协调
            // 对象在线程内统一删除，并以事件循环等待线程退出；该流程必须在 QML
            // 对象树开始销毁之前调用，避免重入析构导致父子对象顺序错乱。
            auto *retirer = new QObject;
            retirer->moveToThread(thread);
            QEventLoop waitLoop;
            QObject::connect(thread, &QThread::finished, &waitLoop, &QEventLoop::quit);
            QMetaObject::invokeMethod(retirer, [retirer, thread, workerEngines]() {
                qDeleteAll(workerEngines);
                retirer->deleteLater();
                QTimer::singleShot(0, [thread]() { thread->quit(); });
            }, Qt::QueuedConnection);
            if (thread->isRunning())
                waitLoop.exec();
        }
        if (thread->isRunning())
            thread->quit();
        thread->wait();
        m_windowThread = nullptr;
        delete thread;
    }
}

QVariantMap ScriptManager::visionEnvironment() const
{
    QVariantMap barcode{
        {QStringLiteral("available"), false},
        {QStringLiteral("engine"), QStringLiteral("ZXing-C++")},
        {QStringLiteral("formats"), QStringList{}}
    };
#ifdef MACHINEVISION_WITH_ZXING
    barcode.insert(QStringLiteral("available"), true);
    barcode.insert(QStringLiteral("formats"), QStringList{
        QStringLiteral("QR Code"), QStringLiteral("Data Matrix"),
        QStringLiteral("Code 128"), QStringLiteral("Code 39"),
        QStringLiteral("EAN/UPC"), QStringLiteral("ITF"),
        QStringLiteral("PDF417"), QStringLiteral("Aztec")
    });
#endif

    QVariantMap ocr{
        {QStringLiteral("available"), false},
        {QStringLiteral("version"), QString()},
        {QStringLiteral("dataPath"), QString()},
        {QStringLiteral("languages"), QStringList{}},
        {QStringLiteral("missingRecommended"), QStringList{}},
        {QStringLiteral("initialized"), false},
        {QStringLiteral("managed"), false},
        {QStringLiteral("activeRevision"), QString()},
        {QStringLiteral("error"), QString()}
    };

    const QVariantMap tessdata = TessdataResolver::resolveEffectiveTessdata();
    const bool managed = tessdata.value(QStringLiteral("managed")).toBool();
    const QString activeRevision =
            tessdata.value(QStringLiteral("activeRevision")).toString();
    const QString dataPath = tessdata.value(QStringLiteral("dataPath")).toString();
    const QStringList languages =
            tessdata.value(QStringLiteral("languages")).toStringList();
    const QString resolutionError = tessdata.value(QStringLiteral("error")).toString();
    ocr.insert(QStringLiteral("dataPath"), dataPath);
    ocr.insert(QStringLiteral("languages"), languages);
    ocr.insert(QStringLiteral("managed"), managed);
    ocr.insert(QStringLiteral("activeRevision"), activeRevision);

#ifdef MACHINEVISION_WITH_TESSERACT
    ocr.insert(QStringLiteral("available"), true);
    const char *rawVersion = tesseract::TessBaseAPI::Version();
    ocr.insert(QStringLiteral("version"),
               rawVersion ? QString::fromLatin1(rawVersion) : QString());

    bool initialized = false;
    QString error = resolutionError;
    if (!dataPath.isEmpty() && !languages.isEmpty()) {
        tesseract::TessBaseAPI api;
        const QString probeLanguage = languages.contains(QStringLiteral("eng"))
                ? QStringLiteral("eng") : languages.first();
        const QByteArray explicitPath = dataPath.toUtf8();
        const QByteArray probeBytes = probeLanguage.toUtf8();
        initialized = api.Init(explicitPath.constData(), probeBytes.constData()) == 0;
        if (!initialized)
            error = QStringLiteral("Tesseract 语言包初始化失败：%1").arg(probeLanguage);
    } else if (error.isEmpty()) {
        error = QStringLiteral("tessdata 目录中未发现 .traineddata 语言包");
    }

    ocr.insert(QStringLiteral("initialized"), initialized);
    ocr.insert(QStringLiteral("error"), error);
#else
    if (managed && !tessdata.value(QStringLiteral("ok")).toBool()) {
        ocr.insert(QStringLiteral("error"), resolutionError);
    } else {
        ocr.insert(QStringLiteral("error"),
                   QStringLiteral("当前构建未启用 Tesseract OCR"));
    }
#endif

    QVariantMap environment{
        {QStringLiteral("barcode"), barcode},
        {QStringLiteral("ocr"), ocr}
    };
    mergeMissingEnvironmentValues(environment, m_runtimeEnvironmentExtensions);
    return environment;
}

void ScriptManager::setRuntimeEnvironmentExtension(
        const QString &name, const QVariantMap &values)
{
    const QString normalized = name.trimmed();
    if (normalized.isEmpty() || normalized.size() > 64
            || normalized.contains(QLatin1Char('.'))
            || normalized.contains(QRegularExpression(
                QStringLiteral("[\\x00-\\x1f\\x7f]")))) {
        return;
    }
    m_runtimeEnvironmentExtensions.insert(normalized, values);
}

void ScriptManager::clearRuntimeEnvironmentExtension(const QString &name)
{
    m_runtimeEnvironmentExtensions.remove(name.trimmed());
}

QVariantMap ScriptManager::runtimeEnvironmentExtensions() const
{
    return m_runtimeEnvironmentExtensions;
}

void ScriptManager::ensureWindowThread()
{
    if (m_windowThread)
        return;
    m_windowThread = new QThread(this);
    m_windowThread->setObjectName(QStringLiteral("WindowScriptWorker"));
    m_windowThread->start();
}

QObject *ScriptManager::viewAt(int index) const
{
    if (index < 0 || index >= m_views.size())
        return nullptr;
    return m_views.at(index);
}

bool ScriptManager::runWindowScript(int index, const QString &code)
{
    auto *engine = qobject_cast<AlgorithmScriptEngine *>(engineAt(index));
    if (!engine)
        return false;
    ensureWindowThread();
    if (engine->thread() == QThread::currentThread()) {
        engine->setLogPrefix(QStringLiteral("窗口%1").arg(index + 1));
        if (!engine->prepareForWorkerThread(m_windowThread)) {
            // 引擎已在主线程创建过 JS 堆（例如手动"执行"过），无法迁移；
            // 退化为主线程同步执行仍可工作，只是没有后台线程收益。
            engine->evaluate(code);
            return true;
        }
    }
    QMetaObject::invokeMethod(engine, "evaluate", Qt::QueuedConnection,
                              Q_ARG(QString, code));
    return true;
}

bool ScriptManager::runWindowScriptWithContext(int index, const QString &code,
                                               const QVariantMap &context)
{
    auto *engine = qobject_cast<AlgorithmScriptEngine *>(engineAt(index));
    if (!engine)
        return false;
    ensureWindowThread();
    if (engine->thread() == QThread::currentThread()) {
        engine->setLogPrefix(QStringLiteral("窗口%1").arg(index + 1));
        if (!engine->prepareForWorkerThread(m_windowThread)) {
            engine->evaluateWithContext(code, context);
            return true;
        }
    }
    QMetaObject::invokeMethod(engine, "evaluateWithContext", Qt::QueuedConnection,
                              Q_ARG(QString, code), Q_ARG(QVariantMap, context));
    return true;
}

bool ScriptManager::runWindowScriptWithCorrelation(
    int index, const QString &code, const QVariantMap &context,
    const QVariantMap &correlation)
{
    auto *engine = qobject_cast<AlgorithmScriptEngine *>(engineAt(index));
    if (!engine)
        return false;
    ensureWindowThread();
    if (engine->thread() == QThread::currentThread()) {
        engine->setLogPrefix(QStringLiteral("窗口%1").arg(index + 1));
        if (!engine->prepareForWorkerThread(m_windowThread)) {
            engine->evaluateWithContextAndCorrelation(
                code, context, correlation);
            return true;
        }
    }
    return QMetaObject::invokeMethod(
        engine, "evaluateWithContextAndCorrelation", Qt::QueuedConnection,
        Q_ARG(QString, code), Q_ARG(QVariantMap, context),
        Q_ARG(QVariantMap, correlation));
}

bool ScriptManager::runWindowScriptWithDebug(
        int index, const QString &code, const QVariantMap &context,
        const QVariantList &breakpoints)
{
    auto *engine = qobject_cast<AlgorithmScriptEngine *>(engineAt(index));
    if (!engine)
        return false;
    ensureWindowThread();
    if (engine->thread() == QThread::currentThread()) {
        engine->setLogPrefix(QStringLiteral("窗口%1").arg(index + 1));
        // 调试必须暂停在脚本线程等待界面命令，不能退化为 UI 线程同步执行，
        // 否则源断点/单步会把界面事件循环一起堵住。
        if (!engine->prepareForWorkerThread(m_windowThread))
            return false;
    }
    return QMetaObject::invokeMethod(
        engine, "evaluateWithDebug", Qt::QueuedConnection,
        Q_ARG(QString, code), Q_ARG(QVariantMap, context),
        Q_ARG(QVariantList, breakpoints));
}

void ScriptManager::continueWindowScriptDebug(int index)
{
    auto *engine = qobject_cast<AlgorithmScriptEngine *>(engineAt(index));
    if (!engine)
        return;
    // 脚本线程此时阻塞在调试等待条件上，不能排队控制命令；这些方法只访问
    // 互斥保护的状态并唤醒条件变量，因此用 DirectConnection 跨线程投递。
    QMetaObject::invokeMethod(engine, "debugContinue", Qt::DirectConnection);
}

void ScriptManager::stepIntoWindowScriptDebug(int index)
{
    auto *engine = qobject_cast<AlgorithmScriptEngine *>(engineAt(index));
    if (!engine)
        return;
    QMetaObject::invokeMethod(engine, "debugStepInto", Qt::DirectConnection);
}

void ScriptManager::stepOverWindowScriptDebug(int index)
{
    auto *engine = qobject_cast<AlgorithmScriptEngine *>(engineAt(index));
    if (!engine)
        return;
    QMetaObject::invokeMethod(engine, "debugStepOver", Qt::DirectConnection);
}

void ScriptManager::stepOutWindowScriptDebug(int index)
{
    auto *engine = qobject_cast<AlgorithmScriptEngine *>(engineAt(index));
    if (!engine)
        return;
    QMetaObject::invokeMethod(engine, "debugStepOut", Qt::DirectConnection);
}

void ScriptManager::pauseWindowScriptDebug(int index)
{
    auto *engine = qobject_cast<AlgorithmScriptEngine *>(engineAt(index));
    if (!engine)
        return;
    QMetaObject::invokeMethod(engine, "debugPause", Qt::DirectConnection);
}

void ScriptManager::setWindowScriptDebugBreakpoints(
        int index, const QVariantList &lines)
{
    auto *engine = qobject_cast<AlgorithmScriptEngine *>(engineAt(index));
    if (!engine)
        return;
    QMetaObject::invokeMethod(engine, "setDebugBreakpoints", Qt::DirectConnection,
                              Q_ARG(QVariantList, lines));
}

void ScriptManager::setWindowScriptDebugVariable(
        int index, const QString &name, const QString &jsonText)
{
    auto *engine = qobject_cast<AlgorithmScriptEngine *>(engineAt(index));
    if (!engine)
        return;
    QMetaObject::invokeMethod(engine, "debugSetVariable", Qt::DirectConnection,
                              Q_ARG(QString, name), Q_ARG(QString, jsonText));
}

bool ScriptManager::validateWindowScript(int index, const QString &code)
{
    auto *engine = qobject_cast<AlgorithmScriptEngine *>(engineAt(index));
    if (!engine)
        return false;
    ensureWindowThread();
    if (engine->thread() == QThread::currentThread()) {
        engine->setLogPrefix(QStringLiteral("窗口%1").arg(index + 1));
        if (!engine->prepareForWorkerThread(m_windowThread)) {
            engine->validateScript(code);
            return true;
        }
    }
    QMetaObject::invokeMethod(engine, "validateScript", Qt::QueuedConnection,
                              Q_ARG(QString, code));
    return true;
}

bool ScriptManager::runHook(int index, const QString &source,
                            const QString &hookName, const QVariantMap &context)
{
    static const QRegularExpression identifier(
        QStringLiteral("^[A-Za-z_$][A-Za-z0-9_$]*$"));
    if (!identifier.match(hookName).hasMatch() || source.trimmed().isEmpty())
        return false;

    const QJsonObject contextObject = QJsonObject::fromVariantMap(context);
    const QString contextJson = QString::fromUtf8(
        QJsonDocument(contextObject).toJson(QJsonDocument::Compact));
    const QString invocation = QStringLiteral(
        "\nif (typeof %1 !== 'function') return { skipped: true };\n"
        "return %1(%2);\n").arg(hookName, contextJson);
    const QString wrapped = QStringLiteral("(function() {\n%1\n%2\n})()\n")
                                .arg(source, invocation);
    return runWindowScript(index, wrapped);
}

void ScriptManager::stopWindowScript(int index)
{
    auto *engine = qobject_cast<AlgorithmScriptEngine *>(engineAt(index));
    if (!engine)
        return;
    // stop() 通过线程安全的原子标志 + QJSEngine::setInterrupted 立即生效，
    // 无需排队（排队会等脚本自行结束，死循环脚本将永远停不下来）。
    engine->stop();
}

void ScriptManager::setAlgorithmManager(QObject *mgr)
{
    // 设置算法管理器，并向所有已创建的脚本引擎同步传递
    if (m_algoMgr != mgr) {
        m_algoMgr = mgr;
        for (auto *e : m_scriptEngines)
            e->setAlgorithmManager(mgr);
        emit algorithmManagerChanged();
    }
}

void ScriptManager::setConnectionMgr(QObject *mgr)
{
    // 设置连接管理器，并向所有已创建的脚本引擎同步传递
    if (m_connectionMgr != mgr) {
        m_connectionMgr = mgr;
        for (auto *e : m_scriptEngines)
            e->setConnectionMgr(mgr);
        emit connectionMgrChanged();
    }
}

void ScriptManager::setCameraManager(QObject *mgr)
{
    if (m_cameraManager != mgr) {
        m_cameraManager = mgr;
        for (auto *e : m_scriptEngines)
            e->setCameraManager(mgr);
        emit cameraManagerChanged();
    }
}

QObject *ScriptManager::globalVariableManager() const
{
    // 获取当前绑定的全局变量管理器
    return m_globalVarMgr;
}

void ScriptManager::setGlobalVariableManager(QObject *mgr)
{
    // 设置全局变量管理器，并向所有已创建的脚本引擎同步传递
    auto *gvm = qobject_cast<GlobalVariableManager *>(mgr);
    if (m_globalVarMgr != gvm) {
        m_globalVarMgr = gvm;
        for (auto *e : m_scriptEngines)
            e->setGlobalVariableManager(gvm);
        emit globalVariableManagerChanged();
    }
}

QObject* ScriptManager::logger() const
{
    // 获取当前绑定的日志记录器
    return m_logger;
}

void ScriptManager::setLogger(QObject *mgr)
{
    // 设置日志记录器，并向所有已创建的脚本引擎同步传递
    auto *l = qobject_cast<Logger *>(mgr);
    if (m_logger != l) {
        m_logger = l;
        for (auto *e : m_scriptEngines)
            e->setLogger(l);
        emit loggerChanged();
    }
}

QObject* ScriptManager::executionController() const
{
    return m_executionController;
}

void ScriptManager::setExecutionController(QObject *mgr)
{
    auto *controller = qobject_cast<ExecutionController *>(mgr);
    if (m_executionController != controller) {
        m_executionController = controller;
        for (auto *e : m_scriptEngines)
            e->setExecutionController(controller);
        emit executionControllerChanged();
    }
}

QObject *ScriptManager::productionStore() const
{
    return m_productionStore;
}

void ScriptManager::setProductionStore(QObject *store)
{
    if (m_productionStore == store)
        return;
    m_productionStore = store;
    for (auto *e : m_scriptEngines)
        e->setProductionStore(store);
    emit productionStoreChanged();
}

QObject *ScriptManager::motionManager() const
{
    return m_motionManager;
}

void ScriptManager::setMotionManager(QObject *manager)
{
    auto *motion = qobject_cast<MotionManager *>(manager);
    if (m_motionManager == motion)
        return;
    m_motionManager = motion;
    for (auto *e : m_scriptEngines)
        e->setMotionManager(motion);
    emit motionManagerChanged();
}

void ScriptManager::setCalibrationManager(QObject *manager)
{
    if (m_calibrationManager == manager)
        return;
    m_calibrationManager = manager;
    for (auto *engine : std::as_const(m_scriptEngines))
        engine->setCalibrationManager(manager);
    emit calibrationManagerChanged();
}

void ScriptManager::setStateMachineRunner(QObject *runner)
{
    if (m_stateMachineRunner == runner)
        return;
    m_stateMachineRunner = runner;
    for (auto *engine : std::as_const(m_scriptEngines))
        engine->setStateMachineRunner(runner);
}

void ScriptManager::setInspectionResultStore(QObject *store)
{
    if (m_inspectionResultStore == store)
        return;
    m_inspectionResultStore = store;
    for (auto *engine : std::as_const(m_scriptEngines))
        engine->setInspectionResultStore(store);
}

AlgorithmScriptEngine *ScriptManager::createEngineInternal(const QString &logPrefix,
                                                             bool registerInList,
                                                             bool offlineMode)
{
    auto *engine = new AlgorithmScriptEngine(this);
    // 管理器持有脚本引擎并负责在脚本线程回收；返回给 QML 的 QObject 默认
    // 会成为 JavaScriptOwnership，QML GC/引擎析构可能在脚本仍在运行时直接
    // 从 GUI 线程析构引擎。
    QQmlEngine::setObjectOwnership(engine, QQmlEngine::CppOwnership);
    if (offlineMode)
        engine->setOfflineMode(true);
    engine->setVariableSnapshotEnabled(registerInList);
    if (m_algoMgr)
        engine->setAlgorithmManager(m_algoMgr);
    if (!offlineMode && m_connectionMgr)
        engine->setConnectionMgr(m_connectionMgr);
    if (!offlineMode && m_cameraManager)
        engine->setCameraManager(m_cameraManager);
    if (!offlineMode && m_globalVarMgr)
        engine->setGlobalVariableManager(m_globalVarMgr);
    if (m_logger)
        engine->setLogger(m_logger);
    if (!offlineMode && m_executionController)
        engine->setExecutionController(m_executionController);
    if (!offlineMode && m_productionStore)
        engine->setProductionStore(m_productionStore);
    if (!offlineMode && m_motionManager)
        engine->setMotionManager(m_motionManager);
    if (m_calibrationManager)
        engine->setCalibrationManager(m_calibrationManager);
    if (!offlineMode && m_stateMachineRunner)
        engine->setStateMachineRunner(m_stateMachineRunner);
    if (!offlineMode && m_inspectionResultStore)
        engine->setInspectionResultStore(m_inspectionResultStore);

    connect(engine, &AlgorithmScriptEngine::scriptError, this,
            [this, engine](const QString &message) {
        if (m_logger)
            m_logger->logError(message);
        const int index = m_scriptEngines.indexOf(engine);
        if (index >= 0)
            emit windowScriptError(index, message);
    });
    connect(engine, &AlgorithmScriptEngine::scriptOutput, this,
            [this, engine](const QString &message) {
        const int index = m_scriptEngines.indexOf(engine);
        if (index >= 0)
            emit windowScriptOutput(index, message);
    });
    connect(engine, &AlgorithmScriptEngine::evaluationFinished, this,
            [this, engine](bool ok, const QVariant &result, const QString &error,
                           const QString &verdict, const QString &resultImageUrl) {
        const int index = m_scriptEngines.indexOf(engine);
        if (index >= 0)
            emit windowScriptFinished(index, ok, result, error, verdict, resultImageUrl);
    });
    connect(engine, &AlgorithmScriptEngine::evaluationFinishedWithContext, this,
            [this, engine](bool ok, const QVariant &result,
                           const QString &error, const QString &verdict,
                           const QString &resultImageUrl,
                           const QVariantMap &correlation) {
        const int index = m_scriptEngines.indexOf(engine);
        if (index >= 0) {
            emit windowScriptFinishedWithContext(
                index, ok, result, error, verdict, resultImageUrl,
                correlation);
        }
    });
    connect(engine, &AlgorithmScriptEngine::profileReady, this,
            [this, engine](const QVariantList &profile) {
        const int index = m_scriptEngines.indexOf(engine);
        if (index >= 0)
            emit windowScriptProfile(index, profile);
    });
    connect(engine, &AlgorithmScriptEngine::variablesSnapshotReady, this,
            [this, engine](const QVariantMap &variables) {
        const int index = m_scriptEngines.indexOf(engine);
        if (index >= 0)
            emit windowScriptVariables(index, variables);
    });
    connect(engine, &AlgorithmScriptEngine::validationFinished, this,
            [this, engine](const QVariantMap &result) {
        const int index = m_scriptEngines.indexOf(engine);
        if (index >= 0)
            emit windowScriptValidated(index, result);
    });
    connect(engine, &AlgorithmScriptEngine::breakpointHit, this,
            [this, engine](const QString &label) {
        const int index = m_scriptEngines.indexOf(engine);
        if (index >= 0)
            emit windowScriptBreakpoint(index, label);
    });
    connect(engine, &AlgorithmScriptEngine::debugPaused, this,
            [this, engine](int line, int column, int depth,
                           const QString &reason,
                           const QVariantMap &variables) {
        const int index = m_scriptEngines.indexOf(engine);
        if (index >= 0) {
            emit windowScriptDebugPaused(index, line, column, depth,
                                         reason, variables);
        }
    });
    connect(engine, &AlgorithmScriptEngine::debugResumed, this,
            [this, engine](const QString &mode) {
        const int index = m_scriptEngines.indexOf(engine);
        if (index >= 0)
            emit windowScriptDebugResumed(index, mode);
    });
    connect(engine, &AlgorithmScriptEngine::debugVariableEdited, this,
            [this, engine](const QString &name, bool ok, const QString &error,
                           const QVariantMap &variables) {
        const int index = m_scriptEngines.indexOf(engine);
        if (index >= 0) {
            emit windowScriptDebugVariableEdited(
                index, name, ok, error, variables);
        }
    });
    if (!logPrefix.isEmpty())
        engine->setLogPrefix(logPrefix);
    if (registerInList) {
        m_scriptEngines.append(engine);
        auto *view = new ScriptEngineView(this);
        view->attachEngine(engine);
        m_views.append(view);
        emit countChanged();
    }
    return engine;
}

QObject* ScriptManager::createEngine()
{
    return createEngineInternal(QString(), true);
}

QObject* ScriptManager::createExecutionEngine()
{
    // 执行引擎不进入窗口引擎列表：它由状态机 runner 收养并负责释放
    return createEngineInternal(QStringLiteral("状态机"), false);
}

QObject *ScriptManager::createOfflineEngine()
{
    return createEngineInternal(QStringLiteral("离线复测"), true, true);
}

void ScriptManager::removeEngineAt(int index)
{
    // 移除并销毁指定索引位置的脚本引擎
    if (index < 0 || index >= m_scriptEngines.size())
        return;
    AlgorithmScriptEngine *engine = m_scriptEngines.takeAt(index);
    if (index < m_views.size())
        delete m_views.takeAt(index);
    if (engine->thread() != QThread::currentThread()
            && m_windowThread && m_windowThread->isRunning()) {
        QObject::disconnect(engine, nullptr, this, nullptr);
        engine->stop();
        QMetaObject::invokeMethod(engine, [engine]() { engine->deleteLater(); },
                                  Qt::QueuedConnection);
    } else {
        delete engine;
    }
    emit countChanged();
}

QObject* ScriptManager::engineAt(int index) const
{
    // 获取指定索引位置的脚本引擎指针
    // 索引越界时返回 nullptr
    if (index >= 0 && index < m_scriptEngines.size())
        return m_scriptEngines[index];
    return nullptr;
}

void ScriptManager::ensureCount(int count)
{
    // 确保脚本引擎数量达到指定值
    // 数量不足时创建新引擎，数量超出时销毁多余引擎
    while (m_scriptEngines.size() < count)
        createEngine();
    while (m_scriptEngines.size() > count)
        removeEngineAt(m_scriptEngines.size() - 1);
    emit countChanged();
}
