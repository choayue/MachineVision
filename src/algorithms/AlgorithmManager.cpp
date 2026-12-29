// 文件: AlgorithmManager.cpp
// 功能: 实现 AlgorithmManager 类——算法管理器，负责算法的创建、删除、查询等生命周期管理

#include "AlgorithmManager.h"
#include "CircleFindAlgorithm.h"
#include "LineFindAlgorithm.h"

#include <QImage>
#include <QMetaObject>
#include <QMetaProperty>
#include <QQmlEngine>

#include <utility>

// 构造函数：初始化算法管理器
AlgorithmManager::AlgorithmManager(QObject *parent)
    : QObject(parent)
{
}

// 析构函数：释放所有算法对象
AlgorithmManager::~AlgorithmManager()
{
    for (auto *algorithm : std::as_const(m_algorithms))
        destroyAlgorithmObject(algorithm);
    m_algorithms.clear();
    m_algorithmProviders.clear();
}

// 获取所有算法的列表，以 QVariantList 形式返回，供 QML 侧使用
QVariantList AlgorithmManager::algorithms() const
{
    QVariantList list;
    for (auto *a : m_algorithms)
        list.append(QVariant::fromValue(static_cast<QObject *>(a)));
    return list;
}

// 获取当前支持的算法类型列表
QStringList AlgorithmManager::algorithmTypes() const
{
    QStringList types{QStringLiteral("lineFind"), QStringLiteral("circleFind")};
    if (m_pluginManager) {
        QStringList pluginTypes;
        if (QMetaObject::invokeMethod(m_pluginManager, "algorithmTypes",
                                      Qt::DirectConnection,
                                      Q_RETURN_ARG(QStringList, pluginTypes))) {
            for (const QString &type : std::as_const(pluginTypes)) {
                if (!types.contains(type))
                    types.append(type);
            }
        }
    }
    types.sort();
    return types;
}

void AlgorithmManager::setPluginManager(QObject *manager)
{
    if (m_pluginManager == manager)
        return;
    if (m_pluginManager)
        disconnect(m_pluginManager, nullptr, this, nullptr);
    m_pluginManager = manager;
    if (m_pluginManager) {
        connect(m_pluginManager, SIGNAL(pluginsChanged()),
                this, SIGNAL(algorithmTypesChanged()));
        connect(m_pluginManager, SIGNAL(pluginsAboutToReload()),
                this, SLOT(handlePluginsAboutToReload()), Qt::DirectConnection);
    }
    emit pluginManagerChanged();
    emit algorithmTypesChanged();
}

void AlgorithmManager::handlePluginsAboutToReload()
{
    removePluginAlgorithms();
}

void AlgorithmManager::destroyAlgorithmObject(QObject *algorithm)
{
    if (!algorithm)
        return;
    const QString providerId = m_algorithmProviders.take(algorithm);
    if (!providerId.isEmpty() && m_pluginManager) {
        QMetaObject::invokeMethod(m_pluginManager, "destroyAlgorithm",
                                  Qt::DirectConnection,
                                  Q_ARG(QString, providerId),
                                  Q_ARG(QObject *, algorithm));
        return;
    }
    delete algorithm;
}

// 根据名称和类型创建一个算法实例，并加入管理列表
void AlgorithmManager::setLastError(const QString &message)
{
    if (m_lastError == message)
        return;
    m_lastError = message;
    emit lastErrorChanged();
}

QObject* AlgorithmManager::createAlgorithm(const QString &name,
                                           const QString &type,
                                           const QVariantMap &config)
{
    if (algorithm(name)) {
        setLastError(QStringLiteral("算法名称已存在：%1").arg(name));
        return nullptr;
    }
    QObject *algo = nullptr;
    QString providerId;

    if (type == QLatin1String("lineFind")) {
        algo = new LineFindAlgorithm(this);
    } else if (type == QLatin1String("circleFind")) {
        algo = new CircleFindAlgorithm(this);
    } else if (type.isEmpty()) {
        setLastError(QStringLiteral("算法类型不能为空"));
        return nullptr;
    } else if (m_pluginManager) {
        QVariantMap result;
        const bool invoked = QMetaObject::invokeMethod(
            m_pluginManager, "createAlgorithmByType", Qt::DirectConnection,
            Q_RETURN_ARG(QVariantMap, result),
            Q_ARG(QString, name),
            Q_ARG(QString, type),
            Q_ARG(QVariantMap, config));
        if (invoked && result.value(QStringLiteral("ok")).toBool()) {
            algo = result.value(QStringLiteral("algorithm")).value<QObject *>();
            providerId = result.value(QStringLiteral("providerId")).toString();
        }
        if (!algo) {
            QString error = result.value(QStringLiteral("error")).toString();
            if (error.isEmpty())
                error = QStringLiteral("不支持的算法类型：%1").arg(type);
            setLastError(error);
            return nullptr;
        }
    } else {
        setLastError(QStringLiteral("不支持的算法类型：%1").arg(type));
        return nullptr;
    }

    setLastError(QString());
    // 管理器持有插件算法并负责释放；未经声明返回给 QML 的无父对象
    // 默认会成为 JavaScriptOwnership，局部引用回收后会留下悬空指针。
    QQmlEngine::setObjectOwnership(algo, QQmlEngine::CppOwnership);
    algo->setProperty("name", name);
    QVariantMap effectiveConfig = config;
    if (algo->inherits("AbstractAlgorithm")
            && (type == QLatin1String("lineFind")
                || type == QLatin1String("circleFind"))) {
        if (!effectiveConfig.contains(QStringLiteral("caliper"))) {
            QVariantMap caliper;
            const QStringList caliperKeys{
                QStringLiteral("x1"), QStringLiteral("y1"),
                QStringLiteral("x2"), QStringLiteral("y2"),
                QStringLiteral("cx"), QStringLiteral("cy"),
                QStringLiteral("innerRadius"), QStringLiteral("outerRadius"),
                QStringLiteral("width")
            };
            for (const QString &key : caliperKeys) {
                if (effectiveConfig.contains(key))
                    caliper.insert(key, effectiveConfig.value(key));
            }
            if (effectiveConfig.contains(QStringLiteral("caliperWidth"))) {
                caliper.insert(QStringLiteral("width"),
                               effectiveConfig.value(QStringLiteral("caliperWidth")));
            }
            if (!caliper.isEmpty())
                effectiveConfig.insert(QStringLiteral("caliper"), caliper);
        }
        if (!effectiveConfig.contains(QStringLiteral("gradientThreshold"))
                && effectiveConfig.contains(QStringLiteral("threshold"))) {
            effectiveConfig.insert(QStringLiteral("gradientThreshold"),
                                   effectiveConfig.value(QStringLiteral("threshold")));
        }
    }
    for (auto it = effectiveConfig.cbegin(); it != effectiveConfig.cend(); ++it)
        algo->setProperty(it.key().toUtf8().constData(), it.value());
    m_algorithms.append(algo);
    if (!providerId.isEmpty())
        m_algorithmProviders.insert(algo, providerId);
    emit algorithmsChanged();
    return algo;
}

// 根据名称删除指定的算法
void AlgorithmManager::removeAlgorithm(const QString &name)
{
    for (int i = 0; i < m_algorithms.size(); ++i) {
        if (m_algorithms[i]->property("name").toString() == name) {
            QObject *algorithm = m_algorithms.takeAt(i);
            destroyAlgorithmObject(algorithm);
            emit algorithmsChanged();
            return;
        }
    }
}

// 根据索引删除指定位置的算法
void AlgorithmManager::removeAlgorithmAt(int index)
{
    if (index >= 0 && index < m_algorithms.size()) {
        QObject *algorithm = m_algorithms.takeAt(index);
        destroyAlgorithmObject(algorithm);
        emit algorithmsChanged();
    }
}

// 根据名称查找并返回算法对象
QObject* AlgorithmManager::algorithm(const QString &name) const
{
    for (auto *a : m_algorithms) {
        if (a->property("name").toString() == name)
            return a;
    }
    return nullptr;
}

// 根据索引查找并返回算法对象
QObject* AlgorithmManager::algorithmAt(int index) const
{
    if (index >= 0 && index < m_algorithms.size())
        return m_algorithms[index];
    return nullptr;
}

QString AlgorithmManager::algorithmProvider(const QString &name) const
{
    QObject *algorithm = this->algorithm(name);
    return algorithm ? m_algorithmProviders.value(algorithm) : QString();
}

QVariantMap AlgorithmManager::algorithmConfiguration(const QString &name) const
{
    QObject *target = algorithm(name);
    if (!target)
        return {};

    QVariantMap config;
    const QMetaObject *meta = target->metaObject();
    for (int i = QObject::staticMetaObject.propertyCount();
         i < meta->propertyCount(); ++i) {
        const QMetaProperty property = meta->property(i);
        const QString propertyName = QString::fromLatin1(property.name());
        if (!property.isWritable() || propertyName == QStringLiteral("name")
            || propertyName == QStringLiteral("algorithmType")) {
            continue;
        }
        config.insert(propertyName, property.read(target));
    }
    return config;
}

bool AlgorithmManager::configureAlgorithm(const QString &name, const QVariantMap &config)
{
    QObject *target = algorithm(name);
    if (!target) {
        setLastError(QStringLiteral("算法不存在：%1").arg(name));
        return false;
    }
    const QMetaObject *meta = target->metaObject();
    for (auto it = config.cbegin(); it != config.cend(); ++it) {
        const QByteArray propertyName = it.key().toUtf8();
        const int index = meta->indexOfProperty(propertyName.constData());
        if (index < 0 || !meta->property(index).isWritable())
            continue;
        target->setProperty(propertyName.constData(), it.value());
    }
    setLastError(QString());
    return true;
}

QVariantMap AlgorithmManager::processAlgorithm(const QString &name,
                                               const QVariantMap &input)
{
    QObject *target = algorithm(name);
    if (!target)
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("算法不存在：%1").arg(name)}};

    QVariantMap effectiveInput = input;
    const QString imagePath = input.value(QStringLiteral("imagePath")).toString();
    if (!imagePath.isEmpty()) {
        const QImage image(imagePath);
        if (image.isNull()) {
            return {{QStringLiteral("ok"), false},
                    {QStringLiteral("error"),
                     QStringLiteral("无法读取图像：%1").arg(imagePath)}};
        }
        effectiveInput.insert(QStringLiteral("image"), QVariant::fromValue(image));
        effectiveInput.remove(QStringLiteral("imagePath"));
    }

    QVariantMap result;
    const bool invoked = QMetaObject::invokeMethod(
        target, "process", Qt::DirectConnection,
        Q_RETURN_ARG(QVariantMap, result),
        Q_ARG(QVariantMap, effectiveInput));
    if (!invoked) {
        return {{QStringLiteral("ok"), false},
                {QStringLiteral("error"), QStringLiteral("算法 process() 调用失败")}};
    }
    return result;
}

void AlgorithmManager::removePluginAlgorithms()
{
    bool changed = false;
    for (int i = m_algorithms.size() - 1; i >= 0; --i) {
        QObject *algorithm = m_algorithms.at(i);
        if (!m_algorithmProviders.contains(algorithm))
            continue;
        m_algorithms.removeAt(i);
        destroyAlgorithmObject(algorithm);
        changed = true;
    }
    if (changed)
        emit algorithmsChanged();
}
