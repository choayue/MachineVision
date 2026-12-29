#ifndef ALGORITHMSCRIPTDEBUGINSTRUMENTER_H
#define ALGORITHMSCRIPTDEBUGINSTRUMENTER_H

#include <QHash>
#include <QList>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QVector>

// 源码调试插桩结果。插桩不插入换行，原始行号保持不变；
// 同一行内插入的调试调用会改变列号，因此保存每行的列映射用于错误定位。
struct ScriptDebugInstrumentation
{
    struct LineInsertion
    {
        int originalColumn = 1;
        int outputStartColumn = 1;
        int length = 0;
    };

    bool ok = false;
    bool parserAvailable = false;
    QString code;
    QString error;
    int errorLine = 0;
    int errorColumn = 0;
    QList<int> hookLines;
    QSet<int> hookLineSet;
    QStringList lexicalNames;
    QSet<QString> readonlyLexicalNames;
    QHash<int, QVector<LineInsertion>> lineInsertions;

    // 把插桩后脚本中的 1-based 列号还原为原始脚本列号。
    int remapColumn(int line, int column) const;
};

// 把普通 JS 脚本转换为带调试钩子的脚本。
// 有 Qt QML 私有解析器时基于 AST 精确插桩；否则退化为逐行插桩。
class ScriptDebugInstrumenter
{
public:
    static ScriptDebugInstrumentation instrument(const QString &source);
    static bool nativeParserAvailable();
};

#endif // ALGORITHMSCRIPTDEBUGINSTRUMENTER_H
