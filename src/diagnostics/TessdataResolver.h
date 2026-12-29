#ifndef TESSDATARESOLVER_H
#define TESSDATARESOLVER_H

#include <QString>
#include <QStringList>
#include <QVariantMap>

namespace TessdataResolver {

// 托管语言包存储目录：MACHINEVISION_OCR_PACK_DIR 优先，否则
// <MACHINEVISION_BASE_DIR 或应用目录上三级>/OcrLanguagePacks。
QString storageDirectory();

// 扫描 tessdata 目录中的 *.traineddata，返回按大小写不敏感排序的基名列表。
QStringList trainedDataLanguages(const QString &dataPath);

// 扫描常见安装位置，返回第一个包含语言包的目录；都没有语言包时返回首个存在的目录。
QString locateTessdataCandidate();

// 解析生效的 tessdata：
// - <storage>/active.json 存在时进入托管模式，校验 generation/languages 与文件完整性；
//   任何错误都返回 ok=false、managed=true，绝不回退外部目录。
// - active.json 不存在时沿用外部探测顺序，managed=false。
QVariantMap resolveEffectiveTessdata();

} // namespace TessdataResolver

#endif // TESSDATARESOLVER_H
