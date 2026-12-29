// 文件: AlgorithmScriptEngine.cpp
// 功能: 实现 AlgorithmScriptEngine 类——算法脚本引擎，封装 QJSEngine，为 JS 脚本提供调用底层
//       算法、连接、全局变量、日志等 API 的能力

#include "AlgorithmScriptEngine.h"
#include "ScriptReference.h"
#include "logging/Logger.h"
#include "execution/ExecutionController.h"
#include "motion/MotionManager.h"
#include "variables/GlobalVariableManager.h"
#include <QJSEngine>
#include <QJSValue>
#include <QJSValueIterator>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QJsonValue>
#include <QMetaObject>
#include <QRegularExpression>
#include <QSet>
#include <QThread>
#include <QDebug>

#include <algorithm>
#include <utility>

namespace {
const QStringList &ignoredGlobalNames()
{
    static const QStringList names{
        QStringLiteral("Object"), QStringLiteral("Function"), QStringLiteral("Array"),
        QStringLiteral("Number"), QStringLiteral("parseFloat"), QStringLiteral("parseInt"),
        QStringLiteral("Infinity"), QStringLiteral("NaN"), QStringLiteral("undefined"),
        QStringLiteral("eval"), QStringLiteral("isFinite"), QStringLiteral("isNaN"),
        QStringLiteral("decodeURI"), QStringLiteral("decodeURIComponent"),
        QStringLiteral("encodeURI"), QStringLiteral("encodeURIComponent"),
        QStringLiteral("Math"), QStringLiteral("Date"), QStringLiteral("Boolean"),
        QStringLiteral("String"), QStringLiteral("RegExp"), QStringLiteral("Error"),
        QStringLiteral("EvalError"), QStringLiteral("RangeError"),
        QStringLiteral("ReferenceError"), QStringLiteral("SyntaxError"),
        QStringLiteral("TypeError"), QStringLiteral("URIError"), QStringLiteral("JSON"),
        QStringLiteral("globalThis"), QStringLiteral("console"), QStringLiteral("machine")
    };
    return names;
}

QVariant compactScriptValue(const QJSValue &value, int depth)
{
    if (value.isUndefined() || value.isNull())
        return QVariant();
    if (value.isBool())
        return value.toBool();
    if (value.isNumber())
        return value.toNumber();
    if (value.isString())
        return value.toString();
    if (depth >= 2 || value.isCallable())
        return QVariant();
    if (value.isArray()) {
        QVariantList list;
        const int length = qMin(50, value.property(QStringLiteral("length")).toInt());
        for (int i = 0; i < length; ++i) {
            const QVariant item = compactScriptValue(value.property(static_cast<quint32>(i)), depth + 1);
            if (item.isValid())
                list.append(item);
        }
        return list;
    }
    if (value.isObject()) {
        QVariantMap map;
        QJSValueIterator iterator(value);
        int count = 0;
        while (iterator.hasNext() && count < 50) {
            iterator.next();
            const QString key = iterator.name();
            if (key.startsWith(QStringLiteral("__")) || key == QStringLiteral("data")
                    || key == QStringLiteral("image") || key == QStringLiteral("inputImage"))
                continue;
            const QVariant item = compactScriptValue(iterator.value(), depth + 1);
            if (!item.isValid())
                continue;
            map.insert(key, item);
            ++count;
        }
        return map;
    }
    return QVariant();
}

QString formatScriptErrorText(const QJSValue &error,
                              const ScriptDebugInstrumentation *instrumentation)
{
    const int line = qMax(1, error.property(QStringLiteral("lineNumber")).toInt());
    int column = qMax(1, error.property(QStringLiteral("columnNumber")).toInt());
    if (instrumentation && instrumentation->ok)
        column = instrumentation->remapColumn(line, column);
    QString message = QStringLiteral("Line %1, column %2: %3")
            .arg(line).arg(column).arg(error.toString());
    const QString stack = error.property(QStringLiteral("stack")).toString().trimmed();
    if (!stack.isEmpty())
        message += QLatin1Char('\n') + stack;
    return message;
}

}

// 构造函数：创建 QJSEngine 和 ScriptApi 实例，并初始化全局 JS 属性
AlgorithmScriptEngine::AlgorithmScriptEngine(QObject *parent)
    : QObject(parent)
    , m_api(new ScriptApi(nullptr))
{
    // QJSEngine 延迟到首次执行脚本时创建：窗口引擎大多没有脚本，
    // 提前建 JS 堆/内置对象会白白占用启动时间和内存。
    m_api->setEngine(this);
}

void AlgorithmScriptEngine::moveToScriptThread(QObject *threadObject)
{
    auto *thread = qobject_cast<QThread *>(threadObject);
    if (!thread || thread == this->thread())
        return;
    // 引擎的 QJSEngine 与 ScriptApi 都是无父对象，必须随引擎一起迁移；
    // 否则工作线程调用 hasFunction/evaluate 会访问主线程的 JS 引擎而崩溃。
    if (parent())
        setParent(nullptr);
    moveToThread(thread);
    if (m_api && m_api->thread() != thread)
        m_api->moveToThread(thread);
    if (m_engine && m_engine->thread() != thread)
        m_engine->moveToThread(thread);
}

bool AlgorithmScriptEngine::prepareForWorkerThread(QThread *thread)
{
    if (!thread || thread == this->thread())
        return true;
    // QJSEngine/ScriptApi 一旦创建就无法再迁移线程；窗口引擎是懒创建的，
    // 正常情况下首次运行前迁移成功，之后一直留在脚本线程。
    if (m_engine || m_api->thread() == thread)
        return m_engine == nullptr;
    if (parent())
        setParent(nullptr);
    m_api->moveToThread(thread);
    moveToThread(thread);
    return true;
}

QJSEngine *AlgorithmScriptEngine::ensureEngine()
{
    if (!m_engine) {
        m_engine = new QJSEngine();
        setupEngine();
    }
    return m_engine;
}

AlgorithmScriptEngine::~AlgorithmScriptEngine()
{
    // QJSValue 成员必须先于 QJSEngine 释放，否则析构 QJSValue 会访问已销毁的引擎
    // QJSValue 成员与 ScriptApi 必须先于 QJSEngine 释放
    {
        QMutexLocker locker(&m_debugMutex);
        m_debugStopRequested = true;
        m_debugPaused = false;
        m_debugPendingEdits.clear();
        m_debugCondition.wakeAll();
    }
    m_uint8ArrayFactory = QJSValue();
    m_debugLexicalReaders.clear();
    m_debugLexicalWriters.clear();
    delete m_api;
    m_api = nullptr;
    delete m_engine;
    m_engine = nullptr;
}

// 设置连接管理器，供脚本 API 调用连接相关功能
void AlgorithmScriptEngine::setConnectionMgr(QObject *mgr)
{
    if (m_offlineMode)
        return;
    m_api->setConnectionMgr(mgr);
}

void AlgorithmScriptEngine::setCameraManager(QObject *mgr)
{
    if (m_offlineMode)
        return;
    m_api->setCameraManager(mgr);
}

// 设置算法管理器，供脚本 API 调用算法相关功能
void AlgorithmScriptEngine::setAlgorithmManager(QObject *mgr)
{
    m_api->setAlgorithmManager(mgr);
}

// 设置全局变量管理器，用于在脚本执行前注入全局变量
void AlgorithmScriptEngine::setGlobalVariableManager(GlobalVariableManager *mgr)
{
    if (m_offlineMode)
        return;
    m_globalVarMgr = mgr;
}

// 设置日志记录器，供脚本中 log/print 函数使用
void AlgorithmScriptEngine::setLogger(QObject *logger)
{
    m_api->setLogger(qobject_cast<Logger *>(logger));
}

void AlgorithmScriptEngine::setExecutionController(ExecutionController *controller)
{
    if (m_offlineMode)
        return;
    m_api->setExecutionController(controller);
}

void AlgorithmScriptEngine::setProductionStore(QObject *store)
{
    if (m_offlineMode)
        return;
    m_api->setProductionStore(store);
}

void AlgorithmScriptEngine::setMotionManager(MotionManager *manager)
{
    if (m_offlineMode)
        return;
    m_api->setMotionManager(manager);
}

void AlgorithmScriptEngine::setCalibrationManager(QObject *manager)
{
    m_api->setCalibrationManager(manager);
}

// 设置日志前缀，用于区分不同脚本的输出
void AlgorithmScriptEngine::setStateMachineRunner(QObject *runner)
{
    if (m_offlineMode)
        return;
    m_api->setStateMachineRunner(runner);
}

void AlgorithmScriptEngine::setInspectionResultStore(QObject *store)
{
    if (m_offlineMode)
        return;
    m_api->setInspectionResultStore(store);
}

void AlgorithmScriptEngine::setDryRun(bool dryRun)
{
    m_api->setDryRun(dryRun);
}

bool AlgorithmScriptEngine::dryRun() const
{
    return m_api->dryRun();
}

void AlgorithmScriptEngine::setOperationMode(const QString &mode)
{
    const QString normalized = mode.trimmed().toLower();
    QString value = QStringLiteral("production");
    if (normalized == QStringLiteral("debug")
            || normalized == QStringLiteral("sample")
            || normalized == QStringLiteral("simulation")) {
        value = QStringLiteral("debug");
    } else if (normalized == QStringLiteral("dryrun")
               || normalized == QStringLiteral("dry-run")) {
        value = QStringLiteral("dryRun");
    }
    m_api->setOperationMode(value);
    if (m_operationMode == value)
        return;
    m_operationMode = value;
    emit operationModeChanged();
}

void AlgorithmScriptEngine::setOfflineMode(bool offlineMode)
{
    if (m_offlineMode == offlineMode)
        return;
    m_offlineMode = offlineMode;
    if (m_offlineMode) {
        m_globalVarMgr = nullptr;
        m_injectedVarNames.clear();
    }
    m_api->setOfflineMode(offlineMode);
    emit offlineModeChanged();
}

bool AlgorithmScriptEngine::offlineMode() const
{
    return m_offlineMode;
}

QVariantMap AlgorithmScriptEngine::offlineGuardReport() const
{
    return m_api->offlineGuardReport();
}

void AlgorithmScriptEngine::clearOfflineGuardReport()
{
    m_api->clearOfflineGuardReport();
}

void AlgorithmScriptEngine::setLogPrefix(const QString &prefix)
{
    m_api->setLogPrefix(prefix);
}

// 初始化 JS 引擎：将 ScriptApi 的各方法注册为 JS 全局函数
void AlgorithmScriptEngine::setupEngine()
{
    QJSValue global = m_engine->globalObject();
    global.setProperty(QStringLiteral("operationMode"), m_operationMode);
    global.setProperty(QStringLiteral("dryRun"), dryRun());

    QJSValue apiObj = m_engine->newQObject(m_api);

    // 注册连接/寄存器相关 JS 函数
    global.setProperty("readRegs",     apiObj.property("readRegs"));
    global.setProperty("writeReg",     apiObj.property("writeReg"));
    global.setProperty("writeRegs",    apiObj.property("writeRegs"));
    global.setProperty("isConnected",  apiObj.property("isConnected"));
    global.setProperty("connStatus",   apiObj.property("connStatus"));
    global.setProperty("connNames",    apiObj.property("connectionNames"));
    global.setProperty("connectionNames", apiObj.property("connectionNames"));

    // 注册算法调用相关 JS 函数
    global.setProperty("callProcess",   apiObj.property("callProcess"));
    global.setProperty("createAlgorithm", apiObj.property("createAlgorithm"));
    global.setProperty("removeAlgorithm", apiObj.property("removeAlgorithm"));
    global.setProperty("algoNames",     apiObj.property("algorithmNames"));
    global.setProperty("algoTypes",     apiObj.property("algorithmTypes"));
    // 函数目录/帮助使用全名，注册同名全局避免 ReferenceError（短名保留兼容）
    global.setProperty("algorithmNames", apiObj.property("algorithmNames"));
    global.setProperty("algorithmTypes", apiObj.property("algorithmTypes"));

    // 注册结果存取相关 JS 函数
    global.setProperty("setResult",    apiObj.property("setResult"));
    global.setProperty("getResult",    apiObj.property("getResult"));
    global.setProperty("clearResults", apiObj.property("clearResults"));

    // 注册采集/显示相关 JS 函数
    global.setProperty("capture",    apiObj.property("capture"));
    global.setProperty("captureWithParams", apiObj.property("captureWithParams"));
    global.setProperty("showResult", apiObj.property("showResult"));
    global.setProperty("setVerdict", apiObj.property("setVerdict"));
    global.setProperty("recordProduction", apiObj.property("recordProduction"));
    global.setProperty("setStatus",  apiObj.property("setStatus"));

    // 注册运动控制相关 JS 函数
    global.setProperty("homeAll",       apiObj.property("homeAll"));
    global.setProperty("homeAxis",      apiObj.property("homeAxis"));
    global.setProperty("moveToPoint",   apiObj.property("moveToPoint"));
    global.setProperty("moveAxes",      apiObj.property("moveAxes"));
    global.setProperty("stopMotion",    apiObj.property("stopMotion"));
    global.setProperty("motionPositions", apiObj.property("motionPositions"));
    global.setProperty("roi", apiObj.property("roi"));
    global.setProperty("lineCaliper", apiObj.property("lineCaliper"));
    global.setProperty("circleCaliper", apiObj.property("circleCaliper"));
    global.setProperty("grayStats", apiObj.property("grayStats"));
    global.setProperty("colorStats", apiObj.property("colorStats"));
    global.setProperty("histogram", apiObj.property("histogram"));
    global.setProperty("otsuThreshold", apiObj.property("otsuThreshold"));
    global.setProperty("findBlobs", apiObj.property("findBlobs"));
    global.setProperty("thresholdImage", apiObj.property("thresholdImage"));
    global.setProperty("morphology", apiObj.property("morphology"));
    global.setProperty("findBlobsBinary", apiObj.property("findBlobsBinary"));
    global.setProperty("findLine", apiObj.property("findLine"));
    global.setProperty("findCircle", apiObj.property("findCircle"));
    global.setProperty("createTemplate", apiObj.property("createTemplate"));
    global.setProperty("loadTemplate", apiObj.property("loadTemplate"));
    global.setProperty("matchTemplate", apiObj.property("matchTemplate"));
    global.setProperty("compareImages", apiObj.property("compareImages"));
    global.setProperty("decodeBarcode", apiObj.property("decodeBarcode"));
    global.setProperty("decodeBarcodes", apiObj.property("decodeBarcodes"));
    global.setProperty("recognizeText", apiObj.property("recognizeText"));
    global.setProperty("showOverlay", apiObj.property("showOverlay"));
    global.setProperty("loadImage", apiObj.property("loadImage"));
    global.setProperty("listImages", apiObj.property("listImages"));
    global.setProperty("pixelToMachine", apiObj.property("pixelToMachine"));
    global.setProperty("mapPixel", apiObj.property("mapPixel"));
    global.setProperty("pixelToMachineWithAngle", apiObj.property("pixelToMachineWithAngle"));
    global.setProperty("calibrationInfo", apiObj.property("calibrationInfo"));
    global.setProperty("raiseEvent", apiObj.property("raiseEvent"));
    global.setProperty("sendText", apiObj.property("sendText"));
    global.setProperty("receiveText", apiObj.property("receiveText"));
    global.setProperty("readNode", apiObj.property("readNode"));
    global.setProperty("writeNode", apiObj.property("writeNode"));
    global.setProperty("plcReadTag", apiObj.property("plcReadTag"));
    global.setProperty("plcWriteTag", apiObj.property("plcWriteTag"));
    global.setProperty("mqttPublish", apiObj.property("mqttPublish"));
    global.setProperty("httpRequest", apiObj.property("httpRequest"));
    global.setProperty("httpGet", apiObj.property("httpGet"));
    global.setProperty("httpPostJson", apiObj.property("httpPostJson"));
    global.setProperty("aiInfer", apiObj.property("aiInfer"));
    global.setProperty("imageToBase64", apiObj.property("imageToBase64"));
    global.setProperty("addInspectionItem", apiObj.property("addInspectionItem"));
    global.setProperty("clearInspectionItems", apiObj.property("clearInspectionItems"));

    // 注册工具类 JS 函数
    global.setProperty("log",     apiObj.property("log"));
    global.setProperty("print",   apiObj.property("log"));
    global.setProperty("now",     apiObj.property("now"));
    global.setProperty("breakpoint", apiObj.property("breakpoint"));
    global.setProperty("delay",   apiObj.property("delay"));
    global.setProperty("offlineGuardReport", apiObj.property("offlineGuardReport"));
    global.setProperty("clearOfflineGuardReport",
                       apiObj.property("clearOfflineGuardReport"));

    QJSValue guardFactory = m_engine->evaluate(QStringLiteral(
        "(function (offlineGuardReport, offlineBlockedResult, original, name) {\n"
        "  return function () {\n"
        "    var report = offlineGuardReport();\n"
        "    if (report && report.enabled === true) {\n"
        "      var operation = arguments.length > 0\n"
        "          ? name + '(' + arguments[0] + ')' : name;\n"
        "      return offlineBlockedResult(operation);\n"
        "    }\n"
        "    return original.apply(this, arguments);\n"
        "  };\n"
        "})"));
    auto guardVariantResult = [&](const QString &name) {
        QJSValue original = global.property(name);
        if (!guardFactory.isCallable() || !original.isCallable())
            return;
        QJSValue guard = guardFactory.call(QJSValueList{
            apiObj.property(QStringLiteral("offlineGuardReport")),
            apiObj.property(QStringLiteral("offlineBlockedResult")),
            original, QJSValue(name)
        });
        if (guard.isCallable())
            global.setProperty(name, guard);
    };
    guardVariantResult(QStringLiteral("readNode"));
    guardVariantResult(QStringLiteral("plcReadTag"));

    // 给现有全局 API 套一层轻量计时器：不改变参数、返回值、异常和 this 语义，
    // 只把调用次数与毫秒耗时累计到引擎私有的 __mvProfile 对象中。
    QJSValue wrapFactory = m_engine->evaluate(QStringLiteral(
        "(function (global) {\n"
        "  global.__mvProfile = {};\n"
        "  return function (name, fn) {\n"
        "    if (typeof fn !== 'function') return fn;\n"
        "    return function () {\n"
        "      var started = Date.now();\n"
        "      try {\n"
        "        return fn.apply(this, arguments);\n"
        "      } finally {\n"
        "        var elapsed = Math.max(0, Date.now() - started);\n"
        "        var profile = global.__mvProfile;\n"
        "        var entry = profile[name];\n"
        "        if (!entry) {\n"
        "          entry = { name: name, calls: 0, totalMs: 0,\n"
        "                    minMs: elapsed, maxMs: elapsed };\n"
        "          profile[name] = entry;\n"
        "        }\n"
        "        entry.calls += 1;\n"
        "        entry.totalMs += elapsed;\n"
        "        if (elapsed < entry.minMs) entry.minMs = elapsed;\n"
        "        if (elapsed > entry.maxMs) entry.maxMs = elapsed;\n"
        "      }\n"
        "    };\n"
        "  };\n"
        "})"));
    if (wrapFactory.isCallable()) {
        QJSValue wrapApi = wrapFactory.call(QJSValueList{global});
        if (wrapApi.isCallable()) {
            QSet<QString> wrappedNames;
            const QStringList canonicalNames = ScriptReference::apiNames();
            for (const QString &name : canonicalNames) {
                if (wrappedNames.contains(name))
                    continue;
                QJSValue fn = global.property(name);
                if (!fn.isCallable())
                    continue;
                global.setProperty(name, wrapApi.call(QJSValueList{QJSValue(name), fn}));
                wrappedNames.insert(name);
            }
            for (const QString &alias : {QStringLiteral("connNames"),
                                         QStringLiteral("algoNames"),
                                         QStringLiteral("print")}) {
                if (wrappedNames.contains(alias))
                    continue;
                QJSValue fn = global.property(alias);
                if (!fn.isCallable())
                    continue;
                global.setProperty(alias, wrapApi.call(QJSValueList{QJSValue(alias), fn}));
                wrappedNames.insert(alias);
            }
        }
    }

    // 调试插桩专用内部钩子；不进入脚本帮助/耗时剖面，也不出现在变量快照中。
    global.setProperty(QStringLiteral("__mvDebugHook"),
                       apiObj.property(QStringLiteral("debugHook")));
    global.setProperty(QStringLiteral("__mvDebugEnter"),
                       apiObj.property(QStringLiteral("debugEnter")));
    global.setProperty(QStringLiteral("__mvDebugLeave"),
                       apiObj.property(QStringLiteral("debugLeave")));
    global.setProperty(QStringLiteral("__mvDebugBind"),
                       apiObj.property(QStringLiteral("debugBind")));
}

void AlgorithmScriptEngine::resetApiProfile()
{
    if (!m_engine)
        return;
    m_engine->globalObject().setProperty(QStringLiteral("__mvProfile"),
                                         m_engine->newObject());
}

QVariantList AlgorithmScriptEngine::apiProfileSnapshot() const
{
    QVariantList result;
    if (!m_engine)
        return result;
    const QJSValue profile = m_engine->globalObject().property(QStringLiteral("__mvProfile"));
    if (!profile.isObject())
        return result;
    QJSValueIterator iterator(profile);
    while (iterator.hasNext()) {
        iterator.next();
        const QJSValue entry = iterator.value();
        const int calls = entry.property(QStringLiteral("calls")).toInt();
        if (calls <= 0)
            continue;
        const QString name = entry.property(QStringLiteral("name")).toString();
        if (name.isEmpty())
            continue;
        const int totalMs = qMax(0, entry.property(QStringLiteral("totalMs")).toInt());
        result.append(QVariantMap{
            {QStringLiteral("name"), name},
            {QStringLiteral("calls"), calls},
            {QStringLiteral("totalMs"), totalMs},
            {QStringLiteral("minMs"), qMax(0, entry.property(QStringLiteral("minMs")).toInt())},
            {QStringLiteral("maxMs"), qMax(0, entry.property(QStringLiteral("maxMs")).toInt())},
            {QStringLiteral("averageMs"), double(totalMs) / double(calls)}
        });
    }
    std::sort(result.begin(), result.end(), [](const QVariant &left, const QVariant &right) {
        const QVariantMap a = left.toMap();
        const QVariantMap b = right.toMap();
        const int totalDiff = b.value(QStringLiteral("totalMs")).toInt()
                - a.value(QStringLiteral("totalMs")).toInt();
        if (totalDiff != 0)
            return totalDiff < 0;
        const int callDiff = b.value(QStringLiteral("calls")).toInt()
                - a.value(QStringLiteral("calls")).toInt();
        if (callDiff != 0)
            return callDiff < 0;
        return a.value(QStringLiteral("name")).toString()
                < b.value(QStringLiteral("name")).toString();
    });
    if (result.size() > 100)
        result = result.mid(0, 100);
    return result;
}

// 执行一段 JS 代码：注入全局变量后求值，返回结果
QVariant AlgorithmScriptEngine::evaluate(const QString &code)
{
    setLastError(QString());
    clearInterrupt();
    QJSValue global = ensureEngine()->globalObject();
    global.setProperty(QStringLiteral("operationMode"), m_operationMode);
    global.setProperty(QStringLiteral("dryRun"), dryRun());
    resetApiProfile();
    injectGlobalVariables();

    QJSValue result = ensureEngine()->evaluate(code);
    if (result.isError()) {
        const QString err = formatScriptError(result);
        setLastError(err);
        emit scriptError(err);
        emit profileReady(apiProfileSnapshot());
        emit evaluationFinished(false, QVariant(), err, m_verdict, m_resultImageUrl);
        if (m_variableSnapshotEnabled)
            emit variablesSnapshotReady(snapshotGlobals());
        return QVariant();
    }
    emit scriptOutput(result.toString());
    const QVariant value = result.toVariant();
    emit profileReady(apiProfileSnapshot());
    emit evaluationFinished(true, value, QString(), m_verdict, m_resultImageUrl);
    if (m_variableSnapshotEnabled)
        emit variablesSnapshotReady(snapshotGlobals());
    return value;
}

QVariant AlgorithmScriptEngine::evaluateWithContext(const QString &code,
                                                    const QVariantMap &context)
{
    return evaluateWithContextInternal(code, context, {}, false);
}

QVariant AlgorithmScriptEngine::evaluateWithContextAndCorrelation(
    const QString &code, const QVariantMap &context,
    const QVariantMap &correlation)
{
    return evaluateWithContextInternal(code, context, correlation, true);
}

QVariant AlgorithmScriptEngine::evaluateWithContextInternal(
    const QString &code, const QVariantMap &context,
    const QVariantMap &correlation, bool correlated)
{
    setLastError(QString());
    clearInterrupt();
    QJSValue global = ensureEngine()->globalObject();
    const QString previousOperationMode = m_api->operationMode();
    const bool previousDryRun = dryRun();
    if (context.contains(QStringLiteral("operationMode"))) {
        const QString requested =
                context.value(QStringLiteral("operationMode")).toString();
        const QString normalized = requested.trimmed().toLower();
        if (normalized == QStringLiteral("debug")
                || normalized == QStringLiteral("sample")
                || normalized == QStringLiteral("simulation")) {
            m_api->setOperationMode(QStringLiteral("debug"));
        } else if (normalized == QStringLiteral("dryrun")
                   || normalized == QStringLiteral("dry-run")) {
            m_api->setOperationMode(QStringLiteral("dryRun"));
        } else {
            m_api->setOperationMode(QStringLiteral("production"));
        }
    }
    if (context.contains(QStringLiteral("dryRun")))
        m_api->setDryRun(context.value(QStringLiteral("dryRun")).toBool());
    resetApiProfile();
    const QStringList injectedVars = injectGlobalVariables();

    QJSValue machine = ensureEngine()->toScriptValue(context);
    const bool hadMachine = global.hasProperty(QStringLiteral("machine"));
    const QJSValue previousMachine = global.property(QStringLiteral("machine"));
    global.setProperty(QStringLiteral("machine"), machine);

    QStringList contextVars;
    for (auto it = context.constBegin(); it != context.constEnd(); ++it) {
        if (it.key().isEmpty() || it.key() == QStringLiteral("machine"))
            continue;
        const bool hadValue = global.hasProperty(it.key());
        const QJSValue previousValue = global.property(it.key());
        global.setProperty(it.key(), ensureEngine()->toScriptValue(it.value()));
        contextVars.append(it.key());
        if (hadValue)
            global.setProperty(QStringLiteral("__machinevision_previous_") + it.key(),
                               previousValue);
    }

    QJSValue result = ensureEngine()->evaluate(code);

    for (const QString &name : std::as_const(contextVars)) {
        const QString previousName = QStringLiteral("__machinevision_previous_") + name;
        if (global.hasProperty(previousName)) {
            global.setProperty(name, global.property(previousName));
            global.deleteProperty(previousName);
        } else {
            global.deleteProperty(name);
        }
    }
    if (hadMachine)
        global.setProperty(QStringLiteral("machine"), previousMachine);
    else
        global.deleteProperty(QStringLiteral("machine"));
    for (const QString &name : injectedVars)
        global.deleteProperty(name);
    m_injectedVarNames.clear();
    m_api->setOperationMode(previousOperationMode);
    m_api->setDryRun(previousDryRun);

    if (result.isError()) {
        const QString err = formatScriptError(result);
        setLastError(err);
        emit scriptError(err);
        emit profileReady(apiProfileSnapshot());
        emit evaluationFinished(false, QVariant(), err, m_verdict, m_resultImageUrl);
        if (correlated) {
            emit evaluationFinishedWithContext(
                false, QVariant(), err, m_verdict, m_resultImageUrl,
                correlation);
        }
        if (m_variableSnapshotEnabled)
            emit variablesSnapshotReady(snapshotGlobals());
        return QVariant();
    }
    emit scriptOutput(result.toString());
    const QVariant value = result.toVariant();
    emit profileReady(apiProfileSnapshot());
    emit evaluationFinished(true, value, QString(), m_verdict, m_resultImageUrl);
    if (correlated) {
        emit evaluationFinishedWithContext(
            true, value, QString(), m_verdict, m_resultImageUrl, correlation);
    }
    if (m_variableSnapshotEnabled)
        emit variablesSnapshotReady(snapshotGlobals());
    return value;
}

QVariant AlgorithmScriptEngine::evaluateWithDebug(const QString &code,
                                                  const QVariantMap &context,
                                                  const QVariantList &breakpoints)
{
    ScriptDebugInstrumentation instrumentation = ScriptDebugInstrumenter::instrument(code);
    if (!instrumentation.ok) {
        const QString err = instrumentation.error.isEmpty()
                ? QStringLiteral("脚本调试插桩失败")
                : instrumentation.error;
        setLastError(err);
        emit scriptError(err);
        emit profileReady(QVariantList());
        emit evaluationFinished(false, QVariant(), err,
                               m_verdict, m_resultImageUrl);
        if (m_variableSnapshotEnabled)
            emit variablesSnapshotReady(snapshotGlobals());
        return QVariant();
    }

    clearDebugLexicalBindings();
    resetDebugSessionState();
    m_debugInstrumentation = std::move(instrumentation);
    m_debugRunInProgress = true;
    {
        QMutexLocker locker(&m_debugMutex);
        m_debugSessionActive = true;
        m_debugPaused = false;
        m_debugStopRequested = false;
        m_debugPauseRequested = false;
        m_debugStepMode = DebugStepMode::StepInto;
        m_debugFirstHookSeen = false;
        m_debugCallDepth = 0;
        m_debugPauseDepth = 0;
        m_debugRequestedBreakpoints.clear();
        for (const QVariant &lineValue : breakpoints) {
            const int line = lineValue.toInt();
            if (line > 0)
                m_debugRequestedBreakpoints.insert(line);
        }
        m_debugHookLines = m_debugInstrumentation.hookLineSet;
        m_debugResolvedBreakpoints.clear();
        for (int line : std::as_const(m_debugRequestedBreakpoints))
            m_debugResolvedBreakpoints.insert(resolveDebugBreakpointLocked(line));
        m_debugPendingEdits.clear();
    }

    const QVariant result = evaluateWithContextInternal(
        m_debugInstrumentation.code, context, {}, false);

    m_debugRunInProgress = false;
    clearDebugLexicalBindings();
    resetDebugSessionState();
    return result;
}

void AlgorithmScriptEngine::setDebugBreakpoints(const QVariantList &lines)
{
    QSet<int> requested;
    for (const QVariant &lineValue : lines) {
        const int line = lineValue.toInt();
        if (line > 0)
            requested.insert(line);
    }
    QMutexLocker locker(&m_debugMutex);
    m_debugRequestedBreakpoints = requested;
    m_debugResolvedBreakpoints.clear();
    if (!m_debugSessionActive)
        return;
    for (int line : std::as_const(m_debugRequestedBreakpoints))
        m_debugResolvedBreakpoints.insert(resolveDebugBreakpointLocked(line));
}

void AlgorithmScriptEngine::debugContinue()
{
    requestDebugStep(DebugStepMode::Continue);
}

void AlgorithmScriptEngine::debugStepInto()
{
    requestDebugStep(DebugStepMode::StepInto);
}

void AlgorithmScriptEngine::debugStepOver()
{
    requestDebugStep(DebugStepMode::StepOver);
}

void AlgorithmScriptEngine::debugStepOut()
{
    requestDebugStep(DebugStepMode::StepOut);
}

void AlgorithmScriptEngine::requestDebugStep(DebugStepMode mode)
{
    QMutexLocker locker(&m_debugMutex);
    if (!m_debugSessionActive || m_debugStopRequested)
        return;
    if (!m_debugPaused && !m_debugPauseRequested && m_debugStepMode == mode)
        return;
    m_debugStepMode = mode;
    m_debugPaused = false;
    m_debugPauseRequested = false;
    m_debugCondition.wakeAll();
}

void AlgorithmScriptEngine::debugPause()
{
    QMutexLocker locker(&m_debugMutex);
    if (!m_debugSessionActive || m_debugPaused || m_debugStopRequested)
        return;
    m_debugPauseRequested = true;
    m_debugCondition.wakeAll();
}

bool AlgorithmScriptEngine::debugSessionActive() const
{
    QMutexLocker locker(&m_debugMutex);
    return m_debugSessionActive;
}

void AlgorithmScriptEngine::debugSetVariable(const QString &name,
                                             const QString &jsonText)
{
    const QString normalizedName = name.trimmed();
    if (!isSafeDebugIdentifier(normalizedName)) {
        emit debugVariableEdited(normalizedName, false,
                                 QStringLiteral("变量名不合法"), QVariantMap());
        return;
    }
    QVariant value;
    bool isNull = false;
    QString error;
    if (!parseDebugJsonValue(jsonText, &value, &isNull, &error)) {
        emit debugVariableEdited(normalizedName, false, error, QVariantMap());
        return;
    }
    {
        QMutexLocker locker(&m_debugMutex);
        if (!m_debugSessionActive || !m_debugPaused || m_debugStopRequested) {
            error = QStringLiteral("脚本未暂停，无法修改变量");
        } else {
            m_debugPendingEdits.append({normalizedName, value, isNull});
            m_debugCondition.wakeAll();
            return;
        }
    }
    emit debugVariableEdited(normalizedName, false, error, QVariantMap());
}

void AlgorithmScriptEngine::debugEnter()
{
    QMutexLocker locker(&m_debugMutex);
    ++m_debugCallDepth;
}

void AlgorithmScriptEngine::debugLeave()
{
    QMutexLocker locker(&m_debugMutex);
    if (m_debugCallDepth > 0)
        --m_debugCallDepth;
}

void AlgorithmScriptEngine::debugBind(const QString &name, const QJSValue &reader,
                                      const QJSValue &writer)
{
    if (name.isEmpty() || !m_debugRunInProgress)
        return;
    if (reader.isCallable())
        m_debugLexicalReaders.insert(name, reader);
    if (writer.isCallable())
        m_debugLexicalWriters.insert(name, writer);
}

void AlgorithmScriptEngine::debugHook(int line, int column)
{
    int depth = 0;
    QString reason;
    {
        QMutexLocker locker(&m_debugMutex);
        if (!m_debugSessionActive || m_debugStopRequested
                || m_evaluationCancelled.load(std::memory_order_relaxed)) {
            return;
        }
        depth = m_debugCallDepth;
        const bool breakpointHit = m_debugResolvedBreakpoints.contains(line);
        const bool firstHook = !m_debugFirstHookSeen;
        m_debugFirstHookSeen = true;
        bool shouldPause = false;
        switch (m_debugStepMode) {
        case DebugStepMode::StepInto:
            shouldPause = true;
            reason = firstHook ? QStringLiteral("entry") : QStringLiteral("step");
            break;
        case DebugStepMode::StepOver:
            if (depth <= m_debugPauseDepth) {
                shouldPause = true;
                reason = QStringLiteral("step");
            }
            break;
        case DebugStepMode::StepOut:
            if (depth < m_debugPauseDepth) {
                shouldPause = true;
                reason = QStringLiteral("step");
            }
            break;
        case DebugStepMode::Pause:
            shouldPause = true;
            reason = QStringLiteral("pause");
            break;
        case DebugStepMode::Continue:
        default:
            break;
        }
        if (breakpointHit) {
            shouldPause = true;
            reason = QStringLiteral("breakpoint");
        }
        if (m_debugPauseRequested) {
            shouldPause = true;
            reason = QStringLiteral("pause");
            m_debugPauseRequested = false;
        }
        if (!shouldPause)
            return;
        m_debugPaused = true;
        m_debugPauseDepth = depth;
    }

    const QVariantMap snapshot = debugSnapshot();
    emit debugPaused(line, column, depth, reason, snapshot);
    emit variablesSnapshotReady(snapshot);

    for (;;) {
        DebugVariableEdit edit;
        bool hasEdit = false;
        bool stopped = false;
        QString resumedMode;
        {
            QMutexLocker locker(&m_debugMutex);
            for (;;) {
                if (m_debugStopRequested
                        || m_evaluationCancelled.load(std::memory_order_relaxed)) {
                    stopped = true;
                    break;
                }
                if (!m_debugPendingEdits.isEmpty()) {
                    edit = m_debugPendingEdits.takeFirst();
                    hasEdit = true;
                    break;
                }
                if (!m_debugPaused) {
                    resumedMode = debugModeName(m_debugStepMode);
                    break;
                }
                m_debugCondition.wait(&m_debugMutex);
            }
        }
        if (stopped)
            break;
        if (hasEdit) {
            if (!m_evaluationCancelled.load(std::memory_order_relaxed))
                applyDebugVariableEdit(edit);
            continue;
        }
        if (!resumedMode.isEmpty())
            emit debugResumed(resumedMode);
        break;
    }
}

QString AlgorithmScriptEngine::formatScriptError(const QJSValue &error) const
{
    return formatScriptErrorText(
        error, m_debugRunInProgress ? &m_debugInstrumentation : nullptr);
}

QVariantMap AlgorithmScriptEngine::debugSnapshot()
{
    QVariantMap snapshot = snapshotGlobals();
    for (auto it = m_debugLexicalReaders.cbegin();
         it != m_debugLexicalReaders.cend(); ++it) {
        const QJSValue reader = it.value();
        if (!reader.isCallable())
            continue;
        const QJSValue result = reader.call();
        if (result.isError() || !result.property(QStringLiteral("ok")).toBool())
            continue;
        const QJSValue value = result.property(QStringLiteral("v"));
        const QVariant compact = compactScriptValue(value, 0);
        if (compact.isValid()) {
            snapshot.insert(it.key(), compact);
        } else if (value.isUndefined() || value.isNull()) {
            snapshot.insert(it.key(), QVariant::fromValue(nullptr));
        }
    }
    return snapshot;
}

void AlgorithmScriptEngine::clearDebugLexicalBindings()
{
    m_debugLexicalReaders.clear();
    m_debugLexicalWriters.clear();
}

void AlgorithmScriptEngine::resetDebugSessionState()
{
    QMutexLocker locker(&m_debugMutex);
    m_debugSessionActive = false;
    m_debugPaused = false;
    m_debugStopRequested = false;
    m_debugPauseRequested = false;
    m_debugStepMode = DebugStepMode::Continue;
    m_debugFirstHookSeen = false;
    m_debugCallDepth = 0;
    m_debugPauseDepth = 0;
    m_debugRequestedBreakpoints.clear();
    m_debugResolvedBreakpoints.clear();
    m_debugHookLines.clear();
    m_debugPendingEdits.clear();
    m_debugCondition.wakeAll();
}

int AlgorithmScriptEngine::resolveDebugBreakpointLocked(int line) const
{
    if (m_debugHookLines.isEmpty())
        return line;
    int resolved = -1;
    for (int hookLine : m_debugHookLines) {
        if (hookLine >= line && (resolved < 0 || hookLine < resolved))
            resolved = hookLine;
    }
    if (resolved < 0) {
        for (int hookLine : m_debugHookLines) {
            if (hookLine <= line && (resolved < 0 || hookLine > resolved))
                resolved = hookLine;
        }
    }
    return resolved < 0 ? line : resolved;
}

QString AlgorithmScriptEngine::debugModeName(DebugStepMode mode) const
{
    switch (mode) {
    case DebugStepMode::StepInto:
        return QStringLiteral("stepInto");
    case DebugStepMode::StepOver:
        return QStringLiteral("stepOver");
    case DebugStepMode::StepOut:
        return QStringLiteral("stepOut");
    case DebugStepMode::Pause:
        return QStringLiteral("pause");
    case DebugStepMode::Continue:
    default:
        return QStringLiteral("continue");
    }
}

void AlgorithmScriptEngine::applyDebugVariableEdit(const DebugVariableEdit &edit)
{
    QString error;
    bool ok = false;
    if (!m_engine) {
        error = QStringLiteral("脚本引擎不可用");
    } else if (m_debugLexicalWriters.contains(edit.name)) {
        const QJSValue newValue = edit.isNull
                ? QJSValue(QJSValue::NullValue)
                : toScriptValue(edit.value);
        const QJSValue writer = m_debugLexicalWriters.value(edit.name);
        const QJSValue writeResult = writer.call(QJSValueList{newValue});
        if (writeResult.isError()) {
            error = writeResult.toString();
        } else if (!writeResult.toBool()) {
            error = QStringLiteral("变量为只读常量或当前无法修改");
        } else {
            const QJSValue reader = m_debugLexicalReaders.value(edit.name);
            const QJSValue readResult = reader.isCallable()
                    ? reader.call() : QJSValue();
            if (!readResult.isError()
                    && readResult.property(QStringLiteral("ok")).toBool()
                    && readResult.property(QStringLiteral("v")).strictlyEquals(newValue)) {
                ok = true;
            } else {
                error = QStringLiteral("变量为只读常量或当前无法修改");
            }
        }
    } else if (m_debugLexicalReaders.contains(edit.name)) {
        error = QStringLiteral("变量为只读常量或当前无法修改");
    } else if (m_engine->globalObject().hasProperty(edit.name)
               && !ignoredGlobalNames().contains(edit.name)
               && !edit.name.startsWith(QStringLiteral("__"))
               && edit.name != QStringLiteral("image")
               && edit.name != QStringLiteral("inputImage")
               && !m_engine->globalObject().property(edit.name).isCallable()) {
        QJSValue global = m_engine->globalObject();
        const QJSValue newValue = edit.isNull
                ? QJSValue(QJSValue::NullValue)
                : toScriptValue(edit.value);
        global.setProperty(edit.name, newValue);
        const QJSValue readback = global.property(edit.name);
        if ((edit.isNull && readback.isNull())
                || (!edit.isNull && readback.strictlyEquals(newValue))) {
            ok = true;
        } else {
            error = QStringLiteral("变量为只读或当前无法修改");
        }
    } else {
        error = QStringLiteral("变量不存在或不可编辑");
    }

    const QVariantMap snapshot = debugSnapshot();
    emit debugVariableEdited(edit.name, ok, error, snapshot);
    emit variablesSnapshotReady(snapshot);
}

bool AlgorithmScriptEngine::parseDebugJsonValue(const QString &text, QVariant *value,
                                                bool *isNull, QString *error)
{
    const QString trimmed = text.trimmed();
    if (trimmed.isEmpty()) {
        if (error)
            *error = QStringLiteral("请输入 JSON 值");
        return false;
    }
    const QByteArray payload = QByteArrayLiteral("{\"v\":")
            + trimmed.toUtf8() + QByteArrayLiteral("}");
    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(payload, &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject()) {
        if (error) {
            *error = QStringLiteral("JSON 解析失败：%1")
                    .arg(parseError.errorString());
        }
        return false;
    }
    const QJsonValue jsonValue = document.object().value(QStringLiteral("v"));
    if (jsonValue.isUndefined()) {
        if (error)
            *error = QStringLiteral("值不能为空");
        return false;
    }
    if (value)
        *value = jsonValue.toVariant();
    if (isNull)
        *isNull = jsonValue.isNull();
    return true;
}

bool AlgorithmScriptEngine::isSafeDebugIdentifier(const QString &name)
{
    static const QRegularExpression pattern(
        QStringLiteral("^[A-Za-z_$][A-Za-z0-9_$]*$"));
    return pattern.match(name).hasMatch();
}

QVariantMap AlgorithmScriptEngine::validateScript(const QString &code)
{
    const QString wrapped = QStringLiteral("(function () {\n") + code
            + QStringLiteral("\n})");
    const QJSValue result = ensureEngine()->evaluate(wrapped);
    if (result.isError()) {
        const int line = qMax(1, result.property(QStringLiteral("lineNumber")).toInt() - 1);
        const int column = qMax(1, result.property(QStringLiteral("columnNumber")).toInt());
        QString message = QStringLiteral("Line %1, column %2: %3")
                .arg(line).arg(column).arg(result.toString());
        const QString stack = result.property(QStringLiteral("stack")).toString().trimmed();
        if (!stack.isEmpty())
            message += QLatin1Char('\n') + stack;
        const QVariantMap failure{{QStringLiteral("ok"), false},
                                  {QStringLiteral("line"), line},
                                  {QStringLiteral("column"), column},
                                  {QStringLiteral("error"), message}};
        emit validationFinished(failure);
        return failure;
    }
    const QVariantMap success{{QStringLiteral("ok"), true},
                              {QStringLiteral("error"), QString()}};
    emit validationFinished(success);
    return success;
}

// 调用 JS 全局函数：按名称查找函数，传入参数列表并执行
QVariant AlgorithmScriptEngine::callFunction(const QString &funcName,
                                             const QVariantList &args)
{
    setLastError(QString());
    clearInterrupt();
    QJSValue func = ensureEngine()->globalObject().property(funcName);
    if (!func.isCallable()) {
        const QString error = QStringLiteral("Function '%1' not found").arg(funcName);
        setLastError(error);
        emit scriptError(error);
        return QVariant();
    }

    QJSValueList jsArgs;
    for (const QVariant &v : args)
        jsArgs.append(ensureEngine()->toScriptValue(v));

    QJSValue result = func.call(jsArgs);
    if (result.isError()) {
        setLastError(result.toString());
        emit scriptError(result.toString());
        return QVariant();
    }
    return result.toVariant();
}

QJSValue AlgorithmScriptEngine::newUint8Array(const QByteArray &bytes)
{
    QJSEngine *engine = ensureEngine();
    if (!m_uint8ArrayFactory.isCallable())
        m_uint8ArrayFactory = engine->evaluate(
            QStringLiteral("(function(buffer) { return new Uint8Array(buffer); })"));
    const QJSValue buffer = engine->toScriptValue(bytes);
    if (!m_uint8ArrayFactory.isCallable())
        return QJSValue();
    return m_uint8ArrayFactory.call(QJSValueList{buffer});
}

void AlgorithmScriptEngine::publishScriptOutput(const QString &message)
{
    emit scriptOutput(message);
}

void AlgorithmScriptEngine::publishBreakpoint(const QString &label)
{
    emit breakpointHit(label);
    if (m_variableSnapshotEnabled)
        emit variablesSnapshotReady(snapshotGlobals());
}

QVariantMap AlgorithmScriptEngine::snapshotGlobals()
{
    QVariantMap snapshot;
    if (!m_engine)
        return snapshot;
    const QJSValue global = m_engine->globalObject();
    QJSValueIterator iterator(global);
    int count = 0;
    while (iterator.hasNext() && count < 200) {
        iterator.next();
        const QString name = iterator.name();
        if (ignoredGlobalNames().contains(name)
                || name.startsWith(QStringLiteral("__"))
                || name == QStringLiteral("image")
                || name == QStringLiteral("inputImage"))
            continue;
        const QVariant value = compactScriptValue(iterator.value(), 0);
        if (!value.isValid())
            continue;
        snapshot.insert(name, value);
        ++count;
    }
    return snapshot;
}

// 检查 JS 全局作用域中是否存在指定名称的可调用函数
bool AlgorithmScriptEngine::hasFunction(const QString &funcName)
{
    return ensureEngine()->globalObject().property(funcName).isCallable();
}

// 中断当前正在执行的脚本
void AlgorithmScriptEngine::stop()
{
    m_evaluationCancelled.store(true, std::memory_order_relaxed);
    {
        QMutexLocker locker(&m_debugMutex);
        m_debugStopRequested = true;
        m_debugPaused = false;
        m_debugPauseRequested = false;
        m_debugPendingEdits.clear();
        m_debugCondition.wakeAll();
    }
    // QJSEngine::setInterrupted 线程安全，可从任意线程立即中断正在执行的脚本，
    // 不能排队到引擎线程（脚本正忙时排队调用永远得不到处理）。
    if (m_engine)
        m_engine->setInterrupted(true);
}

void AlgorithmScriptEngine::clearInterrupt()
{
    m_evaluationCancelled.store(false, std::memory_order_relaxed);
    if (m_engine)
        m_engine->setInterrupted(false);
}

void AlgorithmScriptEngine::setEvaluationCancelled(bool cancelled)
{
    m_evaluationCancelled.store(cancelled, std::memory_order_relaxed);
    if (cancelled) {
        QMutexLocker locker(&m_debugMutex);
        m_debugStopRequested = true;
        m_debugPaused = false;
        m_debugPauseRequested = false;
        m_debugPendingEdits.clear();
        m_debugCondition.wakeAll();
    }
    if (m_engine)
        m_engine->setInterrupted(cancelled);
}

bool AlgorithmScriptEngine::evaluationCancelled() const
{
    return m_evaluationCancelled.load(std::memory_order_relaxed);
}

// 获取结果图像路径
QString AlgorithmScriptEngine::resultImageUrl() const
{
    return m_resultImageUrl;
}

// 设置结果图像路径，若变化则触发 resultImageUrlChanged 信号
void AlgorithmScriptEngine::setResultImageUrl(const QString &url)
{
    if (m_resultImageUrl != url) {
        m_resultImageUrl = url;
        emit resultImageUrlChanged();
        emit resultChanged(m_resultImageUrl, m_verdict);
    }
}

// 获取判定结果（OK/NG）
QString AlgorithmScriptEngine::verdict() const
{
    return m_verdict;
}

// 设置判定结果，若变化则触发 verdictChanged 信号
void AlgorithmScriptEngine::setVerdict(const QString &v)
{
    if (m_verdict != v) {
        m_verdict = v;
        emit verdictChanged();
        emit resultChanged(m_resultImageUrl, m_verdict);
    }
}

QStringList AlgorithmScriptEngine::injectGlobalVariables()
{
    QJSValue global = ensureEngine()->globalObject();
    for (const QString &name : std::as_const(m_injectedVarNames))
        global.deleteProperty(name);
    m_injectedVarNames.clear();

    if (m_offlineMode || !m_globalVarMgr)
        return {};

    const QVariantMap vars = m_globalVarMgr->toScriptValues();
    for (auto it = vars.constBegin(); it != vars.constEnd(); ++it) {
        global.setProperty(it.key(), toScriptValue(it.value()));
        m_injectedVarNames.append(it.key());
    }
    return m_injectedVarNames;
}

QJSValue AlgorithmScriptEngine::toScriptValue(const QVariant &value)
{
    QJSEngine *engine = ensureEngine();
    if (!engine)
        return QJSValue();
    if (value.metaType().id() == qMetaTypeId<QJSValue>())
        return value.value<QJSValue>();

    const int type = value.metaType().id();
    if (type == QMetaType::QVariantMap) {
        QJSValue object = engine->newObject();
        const QVariantMap map = value.toMap();
        for (auto it = map.constBegin(); it != map.constEnd(); ++it)
            object.setProperty(it.key(), toScriptValue(it.value()));
        return object;
    }
    if (type == QMetaType::QVariantHash) {
        QJSValue object = engine->newObject();
        const QVariantHash hash = value.toHash();
        for (auto it = hash.constBegin(); it != hash.constEnd(); ++it)
            object.setProperty(it.key(), toScriptValue(it.value()));
        return object;
    }
    if (type == QMetaType::QVariantList) {
        const QVariantList list = value.toList();
        QJSValue array = engine->newArray(static_cast<quint32>(list.size()));
        for (int index = 0; index < list.size(); ++index) {
            array.setProperty(static_cast<quint32>(index),
                              toScriptValue(list.at(index)));
        }
        return array;
    }
    if (type == QMetaType::QStringList) {
        const QStringList list = value.toStringList();
        QJSValue array = engine->newArray(static_cast<quint32>(list.size()));
        for (int index = 0; index < list.size(); ++index)
            array.setProperty(static_cast<quint32>(index), list.at(index));
        return array;
    }
    return engine->toScriptValue(value);
}

void AlgorithmScriptEngine::setLastError(const QString &message)
{
    if (m_lastError == message)
        return;
    m_lastError = message;
    emit lastErrorChanged();
}
