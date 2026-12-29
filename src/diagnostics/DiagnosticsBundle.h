#ifndef DIAGNOSTICSBUNDLE_H
#define DIAGNOSTICSBUNDLE_H

#include <QObject>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class DiagnosticsBundle : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QString lastBundlePath READ lastBundlePath NOTIFY lastBundlePathChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)
    // 运行时快照来源（由 MainContent 注入，QObject* 避免与具体管理器耦合，
    // 内部以通用属性读取组装 snapshot.json；未注入的部分标记 available:false）。
    Q_PROPERTY(QObject *inspectionStore READ inspectionStore WRITE setInspectionStore
               NOTIFY snapshotSourcesChanged)
    Q_PROPERTY(QObject *stateMachineRunner READ stateMachineRunner
               WRITE setStateMachineRunner NOTIFY snapshotSourcesChanged)
    Q_PROPERTY(QObject *stationReadiness READ stationReadiness
               WRITE setStationReadiness NOTIFY snapshotSourcesChanged)
    Q_PROPERTY(QObject *stationHandshake READ stationHandshake
               WRITE setStationHandshake NOTIFY snapshotSourcesChanged)
    Q_PROPERTY(QObject *acquisitionDiagnostics READ acquisitionDiagnostics
               WRITE setAcquisitionDiagnostics NOTIFY snapshotSourcesChanged)
    Q_PROPERTY(QObject *acceptanceChecklist READ acceptanceChecklist
               WRITE setAcceptanceChecklist NOTIFY snapshotSourcesChanged)
    // 页面层准备的扩展状态（相机/连接/数据库摘要），结构自由。
    Q_PROPERTY(QVariantMap snapshotExtras READ snapshotExtras WRITE setSnapshotExtras
               NOTIFY snapshotSourcesChanged)

public:
    explicit DiagnosticsBundle(QObject *parent = nullptr);

    QString lastBundlePath() const { return m_lastBundlePath; }
    QString lastError() const { return m_lastError; }
    QObject *inspectionStore() const { return m_inspectionStore; }
    QObject *stateMachineRunner() const { return m_stateMachineRunner; }
    QObject *stationReadiness() const { return m_stationReadiness; }
    QObject *stationHandshake() const { return m_stationHandshake; }
    QObject *acquisitionDiagnostics() const { return m_acquisitionDiagnostics; }
    QObject *acceptanceChecklist() const { return m_acceptanceChecklist; }
    QVariantMap snapshotExtras() const { return m_snapshotExtras; }
    void setInspectionStore(QObject *store);
    void setStateMachineRunner(QObject *runner);
    void setStationReadiness(QObject *readiness);
    void setStationHandshake(QObject *handshake);
    void setAcquisitionDiagnostics(QObject *diagnostics);
    void setAcceptanceChecklist(QObject *checklist);
    void setSnapshotExtras(const QVariantMap &extras);

    // 在 <BASE_DIR>/Diagnostics 下创建故障包目录并返回绝对路径。
    Q_INVOKABLE QString createBundle();

signals:
    void lastBundlePathChanged();
    void lastErrorChanged();
    void snapshotSourcesChanged();

private:
    QString baseDirectory() const;
    bool copyFile(const QString &source, const QString &target, QString *error);
    int copyRecentImages(const QString &targetDir, int limit);
    bool copyDatabaseConfig(const QString &targetDir, QString *error);
    QJsonObject buildRuntimeSnapshot() const;
    void setLastError(const QString &error);

    QString m_lastBundlePath;
    QString m_lastError;
    QObject *m_inspectionStore{nullptr};
    QObject *m_stateMachineRunner{nullptr};
    QObject *m_stationReadiness{nullptr};
    QObject *m_stationHandshake{nullptr};
    QObject *m_acquisitionDiagnostics{nullptr};
    QObject *m_acceptanceChecklist{nullptr};
    QVariantMap m_snapshotExtras;
};

#endif // DIAGNOSTICSBUNDLE_H
