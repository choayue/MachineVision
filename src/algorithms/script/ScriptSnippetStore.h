// ScriptSnippetStore.h
// 脚本片段库：每个片段保存为 Scripts/snippets/<id>.json，供所有脚本编辑器共享。
#ifndef SCRIPTSNIPPETSTORE_H
#define SCRIPTSNIPPETSTORE_H

#include <QObject>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class ScriptSnippetStore : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(int revision READ revision NOTIFY revisionChanged)

public:
    explicit ScriptSnippetStore(QObject *parent = nullptr);

    int revision() const;
    Q_INVOKABLE QVariantList snippets() const;
    Q_INVOKABLE QVariantMap saveSnippet(const QVariantMap &snippet);
    Q_INVOKABLE bool removeSnippet(const QString &id);
    Q_INVOKABLE void refresh();
    Q_INVOKABLE QString snippetsDir() const;

signals:
    void revisionChanged();

private:
    int m_revision = 0;
};

#endif // SCRIPTSNIPPETSTORE_H
