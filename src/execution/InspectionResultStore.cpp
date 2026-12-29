#include "InspectionResultStore.h"

InspectionResultStore::InspectionResultStore(QObject *parent)
    : QObject(parent)
{
}

int InspectionResultStore::okCount() const
{
    int count = 0;
    for (const QVariant &item : m_items) {
        if (item.toMap().value(QStringLiteral("ok")).toBool())
            ++count;
    }
    return count;
}

int InspectionResultStore::ngCount() const
{
    return m_items.size() - okCount();
}

void InspectionResultStore::clear()
{
    if (m_items.isEmpty())
        return;
    m_items.clear();
    emit itemsChanged();
}

void InspectionResultStore::addItem(const QString &name, const QVariant &value,
                                    const QString &unit, bool ok)
{
    if (name.trimmed().isEmpty())
        return;
    m_items.append(QVariantMap{
        {QStringLiteral("name"), name},
        {QStringLiteral("value"), value},
        {QStringLiteral("unit"), unit},
        {QStringLiteral("ok"), ok},
        {QStringLiteral("pointId"), m_currentPointId},
        {QStringLiteral("pointIndex"), m_currentPointIndex}
    });
    // 单次物料检测项通常不会很多，限制上限避免异常脚本无限追加
    while (m_items.size() > 200)
        m_items.removeFirst();
    emit itemsChanged();
}

void InspectionResultStore::setPointContext(const QString &pointId, int pointIndex)
{
    if (m_currentPointId == pointId && m_currentPointIndex == pointIndex)
        return;
    m_currentPointId = pointId;
    m_currentPointIndex = pointIndex;
    emit pointContextChanged();
}

QVariantList InspectionResultStore::itemsForPoint(const QString &pointId, int pointIndex) const
{
    QVariantList result;
    for (const QVariant &value : m_items) {
        const QVariantMap item = value.toMap();
        if (item.value(QStringLiteral("pointId")).toString() == pointId
                && item.value(QStringLiteral("pointIndex")).toInt() == pointIndex)
            result.append(item);
    }
    return result;
}
