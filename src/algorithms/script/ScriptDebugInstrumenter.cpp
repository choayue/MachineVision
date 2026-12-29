#include "ScriptDebugInstrumenter.h"

#include <QChar>
#include <QSet>

#include <algorithm>

#ifdef MACHINEVISION_HAVE_QML_PRIVATE_PARSER
#include <private/qqmljsast_p.h>
#include <private/qqmljsastvisitor_p.h>
#include <private/qqmljsengine_p.h>
#include <private/qqmljslexer_p.h>
#include <private/qqmljsparser_p.h>
#endif

namespace {

enum InsertPriority {
    PriorityBind = 0,
    PriorityOpen = 10,
    PriorityClose = 12,
    PriorityHook = 20
};

struct PendingInsertion
{
    int offset = 0;
    int priority = 0;
    int sequence = 0;
    QString text;
};

int clampOffset(int offset, int size)
{
    return qBound(0, offset, size);
}

ScriptDebugInstrumentation buildInstrumentation(
        const QString &source, QList<PendingInsertion> insertions,
        QList<int> hookLines, QStringList lexicalNames,
        const QSet<QString> &readonlyLexicalNames)
{
    ScriptDebugInstrumentation result;
    result.ok = true;
    result.parserAvailable = ScriptDebugInstrumenter::nativeParserAvailable();
    result.lexicalNames = lexicalNames;
    result.readonlyLexicalNames = readonlyLexicalNames;
    std::sort(hookLines.begin(), hookLines.end());
    hookLines.erase(std::unique(hookLines.begin(), hookLines.end()), hookLines.end());
    result.hookLines = hookLines;
    for (int line : std::as_const(hookLines))
        result.hookLineSet.insert(line);

    std::sort(insertions.begin(), insertions.end(),
              [](const PendingInsertion &left, const PendingInsertion &right) {
        if (left.offset != right.offset)
            return left.offset < right.offset;
        if (left.priority != right.priority)
            return left.priority < right.priority;
        return left.sequence < right.sequence;
    });

    QString output;
    qsizetype reserveSize = source.size();
    for (const PendingInsertion &insertion : std::as_const(insertions))
        reserveSize += insertion.text.size();
    output.reserve(reserveSize);

    int originalLine = 1;
    int originalColumn = 1;
    int outputColumn = 1;
    int insertionIndex = 0;

    for (int position = 0; position <= source.size(); ++position) {
        while (insertionIndex < insertions.size()
               && insertions.at(insertionIndex).offset == position) {
            const PendingInsertion &insertion = insertions.at(insertionIndex++);
            if (insertion.text.isEmpty())
                continue;
            const QString text = insertion.text;
            if (text.contains(QLatin1Char('\n'))) {
                // 插桩从不插入换行，保留原始行号；若未来加入换行则拒绝而不是悄悄破坏映射。
                result.ok = false;
                result.error = QStringLiteral("Debug instrumentation produced a line break");
                return result;
            }
            result.lineInsertions[originalLine].append(
                {originalColumn, outputColumn, static_cast<int>(text.size())});
            output += text;
            outputColumn += static_cast<int>(text.size());
        }
        if (position >= source.size())
            break;
        const QChar character = source.at(position);
        output += character;
        if (character == QLatin1Char('\n')) {
            ++originalLine;
            originalColumn = 1;
            outputColumn = 1;
        } else {
            ++originalColumn;
            ++outputColumn;
        }
    }

    result.code = output;
    return result;
}

#ifdef MACHINEVISION_HAVE_QML_PRIVATE_PARSER

using namespace QQmlJS::AST;
using QQmlJS::SourceLocation;

QString debugHookCall(const SourceLocation &location)
{
    const int line = qMax(1, static_cast<int>(location.startLine));
    const int column = qMax(1, static_cast<int>(location.startColumn));
    return QStringLiteral("__mvDebugHook(%1,%2);").arg(line).arg(column);
}

bool isDirectiveStatement(Node *node)
{
    auto *statement = cast<ExpressionStatement *>(node);
    return statement && statement->expression
            && cast<StringLiteral *>(statement->expression) != nullptr;
}

bool isHookableStatement(Node *node)
{
    if (!node)
        return false;
    if (cast<FunctionDeclaration *>(node)
            || cast<EmptyStatement *>(node)
            || cast<Block *>(node)
            || isDirectiveStatement(node)) {
        return false;
    }
    return true;
}

bool statementListHasHookableStatement(StatementList *list)
{
    for (StatementList *it = list; it; it = it->next) {
        if (isHookableStatement(it->statement))
            return true;
    }
    return false;
}

Node *firstNonDirectiveStatement(StatementList *list)
{
    for (StatementList *it = list; it; it = it->next) {
        Node *statement = it->statement;
        if (!statement)
            continue;
        if (isDirectiveStatement(statement))
            continue;
        return statement;
    }
    return nullptr;
}

class InstrumenterVisitor : public Visitor
{
public:
    explicit InstrumenterVisitor(const QString &source)
        : m_source(source)
    {
        m_sourceSize = m_source.size();
    }

    void prepare(Program *program)
    {
        collectLexicalNames(program);
    }

    QList<PendingInsertion> insertions;
    QList<int> hookLines;
    QStringList lexicalNames;
    QSet<QString> readonlyLexicalNames;

    void throwRecursionDepthError() override {}

    bool visit(StatementList *node) override
    {
        for (StatementList *it = node; it; it = it->next)
            instrumentStatementInList(it->statement);
        return false;
    }

    bool visit(IfStatement *node) override
    {
        if (node->expression)
            node->expression->accept(this);
        const int statementLine = qMax(1, static_cast<int>(node->firstSourceLocation().startLine));
        instrumentBranch(node->ok, statementLine, false);
        if (node->ko) {
            const bool isElseIf = cast<IfStatement *>(node->ko) != nullptr;
            instrumentBranch(node->ko, statementLine, isElseIf);
        }
        return false;
    }

    bool visit(WhileStatement *node) override
    {
        if (node->expression)
            node->expression->accept(this);
        instrumentLoopBody(node->statement);
        return false;
    }

    bool visit(DoWhileStatement *node) override
    {
        instrumentLoopBody(node->statement);
        if (node->expression)
            node->expression->accept(this);
        return false;
    }

    bool visit(ForStatement *node) override
    {
        if (node->initialiser)
            node->initialiser->accept(this);
        if (node->declarations)
            node->declarations->accept(this);
        if (node->condition)
            node->condition->accept(this);
        if (node->expression)
            node->expression->accept(this);
        instrumentLoopBody(node->statement);
        return false;
    }

    bool visit(ForEachStatement *node) override
    {
        if (node->lhs)
            node->lhs->accept(this);
        if (node->expression)
            node->expression->accept(this);
        instrumentLoopBody(node->statement);
        return false;
    }

    bool visit(WithStatement *node) override
    {
        if (node->expression)
            node->expression->accept(this);
        instrumentLoopBody(node->statement);
        return false;
    }

    bool visit(FunctionDeclaration *node) override
    {
        instrumentFunction(node);
        return false;
    }

    bool visit(FunctionExpression *node) override
    {
        instrumentFunction(node);
        return false;
    }

private:
    int clamped(int offset) const
    {
        return qBound(0, offset, m_sourceSize);
    }

    void addInsertion(int offset, int priority, const QString &text)
    {
        insertions.append({clamped(offset), priority, m_sequence++, text});
    }

    void addHook(const SourceLocation &location, int priority = PriorityHook)
    {
        addInsertion(static_cast<int>(location.offset), priority, debugHookCall(location));
        const int line = qMax(1, static_cast<int>(location.startLine));
        hookLines.append(line);
    }

    void instrumentStatementInList(Node *statement)
    {
        if (!statement)
            return;
        if (cast<FunctionDeclaration *>(statement)
                || cast<EmptyStatement *>(statement)
                || cast<Block *>(statement)) {
            statement->accept(this);
            return;
        }
        if (cast<LabelledStatement *>(statement)) {
            addHook(statement->firstSourceLocation());
            statement->accept(this);
            return;
        }
        if (isDirectiveStatement(statement)) {
            statement->accept(this);
            return;
        }
        addHook(statement->firstSourceLocation());
        statement->accept(this);
    }

    void instrumentBranch(Statement *body, int statementLine, bool forceHook)
    {
        if (!body)
            return;
        if (cast<Block *>(body)
                || cast<FunctionDeclaration *>(static_cast<Node *>(body))
                || cast<EmptyStatement *>(body)) {
            body->accept(this);
            return;
        }
        const SourceLocation first = body->firstSourceLocation();
        const bool differentLine =
                qMax(1, static_cast<int>(first.startLine)) > statementLine;
        if (forceHook || differentLine) {
            const SourceLocation last = body->lastSourceLocation();
            const int start = clamped(static_cast<int>(first.offset));
            const int end = clamped(static_cast<int>(last.offset)
                                    + static_cast<int>(last.length));
            addInsertion(start, PriorityOpen,
                         QStringLiteral("{") + debugHookCall(first));
            body->accept(this);
            addInsertion(end, PriorityClose, QStringLiteral("}"));
            return;
        }
        body->accept(this);
    }

    void instrumentLoopBody(Statement *body)
    {
        if (!body)
            return;
        if (cast<FunctionDeclaration *>(static_cast<Node *>(body))) {
            body->accept(this);
            return;
        }
        if (auto *block = cast<Block *>(body)) {
            if (!statementListHasHookableStatement(block->statements)) {
                const SourceLocation lbrace = block->lbraceToken;
                const SourceLocation hookLocation(
                    lbrace.offset + 1, 0, lbrace.startLine, lbrace.startColumn + 1);
                addHook(hookLocation);
            }
            body->accept(this);
            return;
        }
        const SourceLocation first = body->firstSourceLocation();
        const SourceLocation last = body->lastSourceLocation();
        const int start = clamped(static_cast<int>(first.offset));
        const int end = clamped(static_cast<int>(last.offset)
                                + static_cast<int>(last.length));
        addInsertion(start, PriorityOpen,
                     QStringLiteral("{") + debugHookCall(first));
        body->accept(this);
        addInsertion(end, PriorityClose, QStringLiteral("}"));
    }

    void instrumentFunction(FunctionExpression *function)
    {
        if (!function || !function->body)
            return;
        if (function->formals)
            function->formals->accept(this);

        if (function->isArrowFunction && function->lbraceToken.length == 0) {
            int start = static_cast<int>(function->lbraceToken.offset);
            int end = static_cast<int>(function->rbraceToken.offset);
            if (function->lbraceToken.length == 0 && function->lbraceToken.offset == 0)
                start = static_cast<int>(function->body->firstSourceLocation().offset);
            if (function->rbraceToken.length == 0 && function->rbraceToken.offset == 0) {
                const SourceLocation last = function->body->lastSourceLocation();
                end = static_cast<int>(last.offset) + static_cast<int>(last.length);
            }
            if (end <= start) {
                const SourceLocation last = function->body->lastSourceLocation();
                start = static_cast<int>(function->body->firstSourceLocation().offset);
                end = static_cast<int>(last.offset) + static_cast<int>(last.length);
            }
            addInsertion(clamped(start), PriorityOpen,
                         QStringLiteral("{__mvDebugEnter();try{return ("));
            for (StatementList *it = function->body; it; it = it->next) {
                if (auto *expressionStatement = cast<ExpressionStatement *>(it->statement)) {
                    if (expressionStatement->expression)
                        expressionStatement->expression->accept(this);
                } else if (it->statement) {
                    it->statement->accept(this);
                }
            }
            addInsertion(clamped(end), PriorityClose,
                         QStringLiteral(");}finally{__mvDebugLeave();}}"));
            return;
        }

        int rbraceOffset = static_cast<int>(function->rbraceToken.offset);
        if (function->rbraceToken.length == 0) {
            const SourceLocation last = function->body->lastSourceLocation();
            rbraceOffset = static_cast<int>(last.offset) + static_cast<int>(last.length);
        }
        Node *firstExecutable = firstNonDirectiveStatement(function->body);
        int openOffset = rbraceOffset;
        QString openText = QStringLiteral(";__mvDebugEnter();try{");
        if (firstExecutable) {
            openOffset = static_cast<int>(firstExecutable->firstSourceLocation().offset);
            openText = QStringLiteral("__mvDebugEnter();try{");
        }
        addInsertion(clamped(openOffset), PriorityOpen, openText);
        function->body->accept(this);
        addInsertion(clamped(rbraceOffset), PriorityClose,
                     QStringLiteral("}finally{__mvDebugLeave();}"));
    }

    void collectLexicalNames(Program *program)
    {
        if (!program || !program->statements)
            return;
        for (StatementList *it = program->statements; it; it = it->next) {
            auto *variableStatement = cast<VariableStatement *>(it->statement);
            if (!variableStatement)
                continue;
            const SourceLocation kindLocation = variableStatement->declarationKindToken;
            const int kindOffset = static_cast<int>(kindLocation.offset);
            const int kindLength = static_cast<int>(kindLocation.length);
            if (kindOffset < 0 || kindLength <= 0
                    || kindOffset + kindLength > m_source.size()) {
                continue;
            }
            const QString kind = m_source.mid(kindOffset, kindLength);
            if (kind != QStringLiteral("let") && kind != QStringLiteral("const"))
                continue;
            QStringList declaredNames;
            for (VariableDeclarationList *decl = variableStatement->declarations;
                 decl; decl = decl->next) {
                if (!decl->declaration)
                    continue;
                BoundNames names;
                decl->declaration->boundNames(&names);
                for (const BoundName &bound : std::as_const(names)) {
                    if (bound.id.isEmpty() || lexicalNames.contains(bound.id))
                        continue;
                    lexicalNames.append(bound.id);
                    declaredNames.append(bound.id);
                    if (kind == QStringLiteral("const"))
                        readonlyLexicalNames.insert(bound.id);
                }
            }
            if (!declaredNames.isEmpty())
                addLexicalBindings(variableStatement, declaredNames);
        }
    }

    void addLexicalBindings(VariableStatement *statement,
                            const QStringList &names)
    {
        if (!statement || names.isEmpty())
            return;
        const SourceLocation last = statement->lastSourceLocation();
        const int offset = clamped(static_cast<int>(last.offset)
                                   + static_cast<int>(last.length));
        for (const QString &name : names) {
            const QString writer = readonlyLexicalNames.contains(name)
                    ? QStringLiteral("null")
                    : QStringLiteral(
                        "function(v){try{%1=v;return %1===v}catch(e){return false}}")
                          .arg(name);
            addInsertion(offset, PriorityBind,
                         QStringLiteral(";__mvDebugBind(\"%1\","
                                        "function(){try{return{ok:1,v:%1}}"
                                        "catch(e){return{ok:0}}},%2);")
                             .arg(name, writer));
        }
    }

    QString m_source;
    int m_sourceSize = 0;
    int m_sequence = 0;
};

#endif // MACHINEVISION_HAVE_QML_PRIVATE_PARSER

ScriptDebugInstrumentation instrumentFallback(const QString &source)
{
    QList<PendingInsertion> insertions;
    QList<int> hookLines;
    int sequence = 0;
    int lineNumber = 0;
    int lineStart = 0;
    while (lineStart <= source.size()) {
        ++lineNumber;
        int lineEnd = source.indexOf(QLatin1Char('\n'), lineStart);
        if (lineEnd < 0)
            lineEnd = source.size();
        int firstNonSpace = lineStart;
        while (firstNonSpace < lineEnd
               && source.at(firstNonSpace).isSpace()) {
            ++firstNonSpace;
        }
        if (firstNonSpace < lineEnd) {
            const QString trimmed = source.mid(firstNonSpace, lineEnd - firstNonSpace);
            const bool skip = trimmed.startsWith(QStringLiteral("//"))
                    || trimmed.startsWith(QStringLiteral("/*"))
                    || trimmed.startsWith(QStringLiteral("*"))
                    || trimmed.startsWith(QStringLiteral("}"))
                    || trimmed.startsWith(QStringLiteral(")"))
                    || trimmed.startsWith(QStringLiteral("]"))
                    || trimmed.startsWith(QStringLiteral("function "));
            if (!skip) {
                int column = firstNonSpace - lineStart + 1;
                const QString call = QStringLiteral("__mvDebugHook(%1,%2);")
                        .arg(lineNumber).arg(column);
                insertions.append({firstNonSpace, PriorityHook, sequence++, call});
                hookLines.append(lineNumber);
            }
        }
        if (lineEnd >= source.size())
            break;
        lineStart = lineEnd + 1;
    }
    return buildInstrumentation(source, insertions, hookLines, {}, {});
}

} // namespace

bool ScriptDebugInstrumenter::nativeParserAvailable()
{
#ifdef MACHINEVISION_HAVE_QML_PRIVATE_PARSER
    return true;
#else
    return false;
#endif
}

int ScriptDebugInstrumentation::remapColumn(int line, int column) const
{
    const int requested = qMax(1, column);
    const auto found = lineInsertions.constFind(line);
    if (found == lineInsertions.constEnd())
        return requested;
    int removed = 0;
    for (const LineInsertion &insertion : *found) {
        if (requested >= insertion.outputStartColumn
                && requested < insertion.outputStartColumn + insertion.length) {
            return qMax(1, insertion.originalColumn);
        }
        if (insertion.outputStartColumn + insertion.length <= requested) {
            removed += insertion.length;
        } else {
            break;
        }
    }
    return qMax(1, requested - removed);
}

ScriptDebugInstrumentation ScriptDebugInstrumenter::instrument(const QString &source)
{
#ifdef MACHINEVISION_HAVE_QML_PRIVATE_PARSER
    QQmlJS::Engine engine;
    QQmlJS::Lexer lexer(&engine);
    QQmlJS::Parser parser(&engine);
    engine.setCode(source);
    lexer.setCode(source, 1, false);
    if (!parser.parseProgram()) {
        ScriptDebugInstrumentation failure;
        failure.ok = false;
        failure.parserAvailable = true;
        const int line = qMax(1, static_cast<int>(parser.errorLineNumber()));
        const int column = qMax(1, static_cast<int>(parser.errorColumnNumber()));
        failure.errorLine = line;
        failure.errorColumn = column;
        failure.error = QStringLiteral("Line %1, column %2: %3")
                .arg(line).arg(column).arg(parser.errorMessage());
        return failure;
    }
    InstrumenterVisitor visitor(source);
    Program *program = cast<Program *>(parser.rootNode());
    visitor.prepare(program);
    if (program)
        program->accept(&visitor);
    ScriptDebugInstrumentation result = buildInstrumentation(
        source, visitor.insertions, visitor.hookLines, visitor.lexicalNames,
        visitor.readonlyLexicalNames);
    result.parserAvailable = true;
    return result;
#else
    return instrumentFallback(source);
#endif
}
