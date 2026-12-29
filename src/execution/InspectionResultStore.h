// InspectionResultStore.h
// 当前物料的检测项结果：由脚本 addInspectionItem() 写入，运行页「运行数据」表格展示。
#ifndef INSPECTIONRESULTSTORE_H
#define INSPECTIONRESULTSTORE_H

#include <QObject>
#include <QVariant>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

class InspectionResultStore : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QVariantList items READ items NOTIFY itemsChanged)
    Q_PROPERTY(int okCount READ okCount NOTIFY itemsChanged)
    Q_PROPERTY(int ngCount READ ngCount NOTIFY itemsChanged)
    Q_PROPERTY(QString currentPointId READ currentPointId NOTIFY pointContextChanged)
    Q_PROPERTY(int currentPointIndex READ currentPointIndex NOTIFY pointContextChanged)

public:
    explicit InspectionResultStore(QObject *parent = nullptr);

    QVariantList items() const { return m_items; }
    int okCount() const;
    int ngCount() const;
    QString currentPointId() const { return m_currentPointId; }
    int currentPointIndex() const { return m_currentPointIndex; }

    // 清空当前物料结果（每次开始新检测时调用）
    Q_INVOKABLE void clear();
    // 追加一个检测项：名称、值、单位、OK/NG
    Q_INVOKABLE void addItem(const QString &name, const QVariant &value,
                             const QString &unit, bool ok);
    // 阵列扫描时由 StateMachineRunner 设置当前点位，后续 addItem 自动带上点位。
    Q_INVOKABLE void setPointContext(const QString &pointId, int pointIndex);
    Q_INVOKABLE QVariantList itemsForPoint(const QString &pointId, int pointIndex) const;

signals:
    void itemsChanged();
    void pointContextChanged();

private:
    QVariantList m_items;
    QString m_currentPointId;
    int m_currentPointIndex{-1};
};

#endif // INSPECTIONRESULTSTORE_H
