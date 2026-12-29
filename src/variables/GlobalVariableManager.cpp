// GlobalVariableManager.cpp - 全局变量管理器实现
// 提供全局变量的增删改查功能，支持从 JSON 文件加载和保存变量。
// 变量按名称索引，支持 number、boolean、string 和结构化 json 类型。

#include "GlobalVariableManager.h"
#include <QFile>
#include <QSaveFile>
#include <QFileInfo>
#include <QDir>
#include <QJsonDocument>
#include <QJsonArray>
#include <QJsonObject>
#include <QJsonParseError>
#include <QJsonValue>
#include <QJSValue>

namespace {

bool typedValue(const QString &type, const QVariant &value, QVariant *typed)
{
    QVariant candidate = value;
    if (candidate.metaType().id() == qMetaTypeId<QJSValue>())
        candidate = candidate.value<QJSValue>().toVariant();
    if (type == QLatin1String("number")) {
        *typed = QVariant(candidate.toDouble());
        return true;
    }
    if (type == QLatin1String("boolean")) {
        *typed = QVariant(candidate.toBool());
        return true;
    }
    if (type == QLatin1String("json")) {
        if (candidate.metaType().id() == QMetaType::QString) {
            QJsonParseError error;
            const QJsonDocument document = QJsonDocument::fromJson(
                        candidate.toString().toUtf8(), &error);
            if (error.error != QJsonParseError::NoError
                    || (!document.isObject() && !document.isArray())) {
                return false;
            }
            candidate = document.toVariant();
        }
        const QJsonValue json = QJsonValue::fromVariant(candidate);
        if (!json.isObject() && !json.isArray())
            return false;
        *typed = json.toVariant();
        return true;
    }
    // 未知类型保留原值，避免旧文件或未来类型在重新保存时被降级成字符串。
    *typed = candidate;
    return true;
}

} // namespace

GlobalVariableManager::GlobalVariableManager(QObject *parent)
    : QObject(parent)
{
}

// 获取所有变量的列表
// 将内部变量列表转换为 QVariantList，每个元素包含 name、type、value 字段
QVariantList GlobalVariableManager::variables() const
{
    QVariantList list;
    for (const auto &v : m_variables) {
        QVariantMap item;
        item["name"] = v.name;
        item["type"] = v.type;
        item["value"] = v.value;
        item["group"] = v.group;
        list.append(item);
    }
    return list;
}

QStringList GlobalVariableManager::groups() const
{
    return m_groups;
}

QString GlobalVariableManager::normalizedGroup(const QString &group)
{
    return group.trimmed();
}

bool GlobalVariableManager::ensureGroup(const QString &group)
{
    const QString normalized = normalizedGroup(group);
    if (normalized.isEmpty() || m_groups.contains(normalized))
        return false;
    m_groups.append(normalized);
    return true;
}

// 添加或更新变量；无效 JSON 不修改已有变量
bool GlobalVariableManager::addVariable(const QString &name, const QString &type,
                                        const QVariant &value)
{
    QVariant typed;
    if (!typedValue(type, value, &typed))
        return false;

    for (auto &v : m_variables) {
        if (v.name == name) {
            v.type = type;
            v.value = typed;
            emit variablesChanged();
            return true;
        }
    }
    m_variables.append({name, type, typed, QString()});
    emit variablesChanged();
    return true;
}

bool GlobalVariableManager::addVariableWithGroup(const QString &name, const QString &type,
                                                 const QVariant &value, const QString &group)
{
    QVariant typed;
    if (!typedValue(type, value, &typed))
        return false;

    const QString normalized = normalizedGroup(group);
    const bool groupAdded = ensureGroup(normalized);

    for (auto &v : m_variables) {
        if (v.name == name) {
            v.type = type;
            v.value = typed;
            v.group = normalized;
            if (groupAdded)
                emit groupsChanged();
            emit variablesChanged();
            return true;
        }
    }
    m_variables.append({name, type, typed, normalized});
    if (groupAdded)
        emit groupsChanged();
    emit variablesChanged();
    return true;
}

bool GlobalVariableManager::setVariableGroup(const QString &name, const QString &group)
{
    const QString normalized = normalizedGroup(group);
    for (int i = 0; i < m_variables.size(); ++i) {
        if (m_variables[i].name != name)
            continue;
        const bool groupAdded = ensureGroup(normalized);
        if (m_variables[i].group == normalized) {
            if (groupAdded)
                emit groupsChanged();
            return true;
        }
        m_variables[i].group = normalized;
        if (groupAdded)
            emit groupsChanged();
        emit variablesChanged();
        return true;
    }
    return false;
}

bool GlobalVariableManager::addGroup(const QString &group)
{
    if (!ensureGroup(group))
        return false;
    emit groupsChanged();
    return true;
}

bool GlobalVariableManager::renameGroup(const QString &oldName, const QString &newName)
{
    const QString oldNormalized = normalizedGroup(oldName);
    const QString newNormalized = normalizedGroup(newName);
    if (oldNormalized.isEmpty() || newNormalized.isEmpty()
            || oldNormalized == newNormalized || m_groups.contains(newNormalized)
            || !m_groups.contains(oldNormalized))
        return false;

    m_groups[m_groups.indexOf(oldNormalized)] = newNormalized;
    bool variablesMoved = false;
    for (auto &v : m_variables) {
        if (v.group == oldNormalized) {
            v.group = newNormalized;
            variablesMoved = true;
        }
    }
    emit groupsChanged();
    if (variablesMoved)
        emit variablesChanged();
    return true;
}

bool GlobalVariableManager::removeGroup(const QString &group)
{
    const QString normalized = normalizedGroup(group);
    const int index = m_groups.indexOf(normalized);
    if (normalized.isEmpty() || index < 0)
        return false;

    m_groups.removeAt(index);
    bool variablesMoved = false;
    for (auto &v : m_variables) {
        if (v.group == normalized) {
            v.group.clear();
            variablesMoved = true;
        }
    }
    emit groupsChanged();
    if (variablesMoved)
        emit variablesChanged();
    return true;
}

void GlobalVariableManager::setGroups(const QStringList &groups)
{
    QStringList normalized;
    for (const QString &group : groups) {
        const QString value = normalizedGroup(group);
        if (!value.isEmpty() && !normalized.contains(value))
            normalized.append(value);
    }
    if (normalized == m_groups)
        return;

    m_groups = normalized;
    bool variablesMoved = false;
    for (auto &v : m_variables) {
        if (!v.group.isEmpty() && !m_groups.contains(v.group)) {
            v.group.clear();
            variablesMoved = true;
        }
    }
    emit groupsChanged();
    if (variablesMoved)
        emit variablesChanged();
}

// 按名称删除变量
// 遍历查找并移除匹配的变量，找到后发射变更信号
void GlobalVariableManager::removeVariable(const QString &name)
{
    for (int i = 0; i < m_variables.size(); ++i) {
        if (m_variables[i].name == name) {
            m_variables.removeAt(i);
            emit variablesChanged();
            return;
        }
    }
}

// 按名称获取单个变量
// 返回包含 name、type、value 的 QVariantMap，未找到时返回空 map
QVariantMap GlobalVariableManager::getVariable(const QString &name) const
{
    for (const auto &v : m_variables) {
        if (v.name == name) {
            QVariantMap item;
            item["name"] = v.name;
            item["type"] = v.type;
            item["value"] = v.value;
            item["group"] = v.group;
            return item;
        }
    }
    return {};
}

// 从 JSON 文件加载变量列表
// 解析文件中 "variables" 数组，清空现有变量后全部加载
void GlobalVariableManager::loadFromFile(const QString &path)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text))
        return;

    const QJsonDocument doc = QJsonDocument::fromJson(file.readAll());
    if (!doc.isObject())
        return; // 文件损坏时保留内存中的变量，避免静默清空
    // 缺少 variables 数组（如选错文件）时同样保留内存变量，避免静默清空
    if (!doc.object().value("variables").isArray())
        return;
    const QJsonArray arr = doc.object().value("variables").toArray();

    QStringList loadedGroups;
    const QJsonArray groupArray = doc.object().value("groups").toArray();
    for (const auto &val : groupArray) {
        const QString group = normalizedGroup(val.toString());
        if (!group.isEmpty() && !loadedGroups.contains(group))
            loadedGroups.append(group);
    }

    QList<Var> loadedVariables;
    for (const auto &val : arr) {
        QJsonObject obj = val.toObject();
        Var v;
        v.name = obj["name"].toString();
        v.type = obj["type"].toString();
        v.value = obj["value"].toVariant();
        v.group = normalizedGroup(obj["group"].toString());
        // 旧版文件没有 group 字段：变量自然进入“未分组”。
        if (!v.group.isEmpty() && !loadedGroups.contains(v.group))
            loadedGroups.append(v.group);
        loadedVariables.append(v);
    }
    m_groups = loadedGroups;
    m_variables = loadedVariables;
    emit groupsChanged();
    emit variablesChanged();
}

// 将变量列表保存到 JSON 文件
// 将内部变量列表序列化为 JSON 数组，以格式化 JSON 写入文件
bool GlobalVariableManager::saveToFile(const QString &path) const
{
    QJsonArray arr;
    for (const auto &v : m_variables) {
        QJsonObject obj;
        obj["name"] = v.name;
        obj["type"] = v.type;
        obj["value"] = QJsonValue::fromVariant(v.value);
        obj["group"] = v.group;
        arr.append(obj);
    }

    QJsonArray groups;
    for (const QString &group : m_groups)
        groups.append(group);

    QJsonObject root;
    root["variables"] = arr;
    root["groups"] = groups;

    QDir().mkpath(QFileInfo(path).absolutePath());
    // 原子写入并如实返回结果，避免写失败被静默吞掉、崩溃留下半截文件
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Text))
        return false;
    const QByteArray data = QJsonDocument(root).toJson(QJsonDocument::Indented);
    if (file.write(data) != data.size())
        return false;
    return file.commit();
}

// 将变量转换为脚本可用的键值对映射
// 以变量名为键、变量值为值，生成 QVariantMap 供脚本引擎使用
QVariantMap GlobalVariableManager::toScriptValues() const
{
    QVariantMap map;
    for (const auto &v : m_variables)
        map[v.name] = v.value;
    return map;
}
