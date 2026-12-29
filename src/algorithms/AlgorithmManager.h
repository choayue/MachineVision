#ifndef ALGORITHMMANAGER_H
#define ALGORITHMMANAGER_H

#include <QObject>
#include <QHash>
#include <QList>
#include <QPointer>
#include <QtQml/qqmlregistration.h>
#include "AbstractAlgorithm.h"

// 算法管理器，负责算法的生命周期管理，包括创建、删除和查询。
// 注册为 QML 元素，可在 QML 中直接使用。
class AlgorithmManager : public QObject
{
    Q_OBJECT
    // 当前所有算法对象的列表
    Q_PROPERTY(QVariantList algorithms READ algorithms NOTIFY algorithmsChanged)
    // 当前算法对象的数量
    Q_PROPERTY(int algorithmCount READ algorithmCount NOTIFY algorithmsChanged)
    // 系统支持的所有算法类型名称列表（内置 + 算法插件）
    Q_PROPERTY(QStringList algorithmTypes READ algorithmTypes NOTIFY algorithmTypesChanged)
    Q_PROPERTY(QObject* pluginManager READ pluginManager WRITE setPluginManager
               NOTIFY pluginManagerChanged)
    // 最近一次创建/删除失败的原因（未知类型等）
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)
    // 注册为 QML 可用元素
    QML_ELEMENT

public:
    // 构造函数
    // @param parent 父对象指针
    explicit AlgorithmManager(QObject *parent = nullptr);

    QString lastError() const { return m_lastError; }
    // 析构函数，释放所有管理的算法对象
    ~AlgorithmManager() override;

    // 获取当前所有算法对象的列表
    Q_INVOKABLE QVariantList algorithms() const;
    // 获取当前算法对象的数量
    int algorithmCount() const { return m_algorithms.size(); }
    // 获取系统支持的所有算法类型名称列表
    Q_INVOKABLE QStringList algorithmTypes() const;

    // 创建指定名称和类型的算法实例（可在 QML 中调用）
    // @param name 算法名称
    // @param type 算法类型（lineFind / circleFind 或插件类型）
    // @return 创建的算法对象指针
    Q_INVOKABLE QObject* createAlgorithm(const QString &name,
                                         const QString &type = {},
                                         const QVariantMap &config = {});
    // 按名称移除算法（可在 QML 中调用）
    // @param name 要移除的算法名称
    Q_INVOKABLE void removeAlgorithm(const QString &name);
    // 按索引移除算法（可在 QML 中调用）
    // @param index 要移除的算法索引
    Q_INVOKABLE void removeAlgorithmAt(int index);
    // 按名称查找算法（可在 QML 中调用）
    // @param name 算法名称
    // @return 算法对象指针，未找到返回 nullptr
    Q_INVOKABLE QObject* algorithm(const QString &name) const;
    // 按索引获取算法（可在 QML 中调用）
    // @param index 算法索引
    // @return 算法对象指针
    Q_INVOKABLE QObject* algorithmAt(int index) const;
    Q_INVOKABLE QString algorithmProvider(const QString &name) const;
    Q_INVOKABLE QVariantMap algorithmConfiguration(const QString &name) const;
    Q_INVOKABLE bool configureAlgorithm(const QString &name, const QVariantMap &config);
    Q_INVOKABLE QVariantMap processAlgorithm(const QString &name, const QVariantMap &input);
    // 插件卸载前必须释放由插件创建的全部算法对象。
    Q_INVOKABLE void removePluginAlgorithms();
    QObject *pluginManager() const { return m_pluginManager.data(); }
    void setPluginManager(QObject *manager);

signals:
    void lastErrorChanged();
    // 当算法列表发生变更（新增或删除）时发射
    void algorithmsChanged();
    void algorithmTypesChanged();
    void pluginManagerChanged();

private slots:
    void handlePluginsAboutToReload();

private:
    void setLastError(const QString &message);
    void destroyAlgorithmObject(QObject *algorithm);
    QString m_lastError;
    // 内置和插件算法对象列表
    QList<QObject *> m_algorithms;
    // 插件算法对应的 provider id
    QHash<QObject *, QString> m_algorithmProviders;
    QPointer<QObject> m_pluginManager;
};

#endif // ALGORITHMMANAGER_H
