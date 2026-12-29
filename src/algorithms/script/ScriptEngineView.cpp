#include "ScriptEngineView.h"

#include "algorithms/script/AlgorithmScriptEngine.h"

ScriptEngineView::ScriptEngineView(QObject *parent)
    : QObject(parent)
{
}

void ScriptEngineView::attachEngine(AlgorithmScriptEngine *engine)
{
    if (m_engine == engine)
        return;
    if (m_engine)
        disconnect(m_engine, nullptr, this, nullptr);
    m_engine = engine;
    if (!m_engine)
        return;
    // 发送方在引擎线程；接收方在主线程，AutoConnection 会自动排队
    connect(m_engine, &AlgorithmScriptEngine::resultChanged,
            this, &ScriptEngineView::updateResult);
    connect(m_engine, &AlgorithmScriptEngine::scriptError,
            this, [this](const QString &message) {
        m_lastError = message;
        emit lastErrorChanged();
    });
    // 引擎每次执行会清空 lastError，镜像需跟随清空，避免成功后仍显示旧错误
    connect(m_engine, &AlgorithmScriptEngine::lastErrorChanged, this, [this]() {
        if (!m_engine)
            return;
        m_lastError = m_engine->lastError();
        emit lastErrorChanged();
    });
}

void ScriptEngineView::updateResult(const QString &imageUrl, const QString &verdict)
{
    if (m_resultImageUrl != imageUrl) {
        m_resultImageUrl = imageUrl;
        emit resultImageUrlChanged();
    }
    if (m_verdict != verdict) {
        m_verdict = verdict;
        emit verdictChanged();
    }
}

void ScriptEngineView::evaluate(const QString &code)
{
    if (!m_engine)
        return;
    QMetaObject::invokeMethod(m_engine, "evaluate", Qt::QueuedConnection,
                              Q_ARG(QString, code));
}

void ScriptEngineView::stop()
{
    if (!m_engine)
        return;
    m_engine->stop();
}
