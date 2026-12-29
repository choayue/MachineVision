#include "ScriptReference.h"

namespace {
struct Entry {
    const char *name;
    const char *signature;
    const char *category;
    const char *description;
};

const Entry kEntries[] = {
    {"setResult", "setResult(key, value)", "结果与判定",
     "保存一个键值结果，供后续脚本读取。"},
    {"getResult", "getResult(key)", "结果与判定",
     "读取之前 setResult 保存的值。"},
    {"clearResults", "clearResults()", "结果与判定",
     "清除当前脚本引擎的全部结果。"},
    {"setVerdict", "setVerdict(\"ok\"|\"ng\")", "结果与判定",
     "设置当前检测判定，运行页会同步显示。"},
    {"setStatus", "setStatus(message)", "结果与判定",
     "把一条状态消息显示到底部状态栏。"},
    {"addInspectionItem", "addInspectionItem(name, value, unit, ok)", "结果与判定",
     "向运行数据表格追加一个检测项。"},
    {"clearInspectionItems", "clearInspectionItems()", "结果与判定",
     "清空当前物料的检测项结果。"},
    {"recordProduction", "recordProduction(record)", "结果与判定",
     "写入一条 PostgreSQL 生产检测记录。"},

    {"capture", "capture(cameraName)", "相机与算法",
     "触发相机拍照，返回图像数据。"},
    {"captureWithParams", "captureWithParams(cameraName, {exposureTimeUs, gain})", "相机与算法",
     "拍照前临时应用曝光/增益等参数；适合同一相机每次采图使用不同参数。"},
    {"showResult", "showResult(pixelData)", "相机与算法",
     "把处理后的像素数据显示到界面。"},
    {"callProcess", "callProcess(algoName, input)", "相机与算法",
     "调用已注册算法，返回处理结果。"},
    {"algorithmNames", "algorithmNames()", "相机与算法",
     "返回所有已注册算法的名称列表。"},
    {"algorithmTypes", "algorithmTypes()", "相机与算法",
     "返回所有已注册算法的类型列表。"},
    {"createAlgorithm", "createAlgorithm(name, type, config)", "相机与算法",
     "按类型创建算法；插件算法会自动从对应算法插件加载。"},
    {"removeAlgorithm", "removeAlgorithm(name)", "相机与算法",
     "删除指定名称的算法并释放其插件资源。"},

    {"readRegs", "readRegs(connName, addr, count)", "通信",
     "从连接读取连续多个寄存器。"},
    {"writeReg", "writeReg(connName, addr, value)", "通信",
     "向连接写入单个寄存器。"},
    {"writeRegs", "writeRegs(connName, addr, values)", "通信",
     "向连接批量写入多个寄存器。"},
    {"readNode", "readNode(connName, nodeId)", "通信",
     "读取 OPC UA 节点值。"},
    {"writeNode", "writeNode(connName, nodeId, value)", "通信",
     "写入 OPC UA 节点值。"},
    {"plcReadTag", "plcReadTag(connName, tagName, dataType)", "通信",
     "读取 EtherNet/IP PLC 标签。"},
    {"plcWriteTag", "plcWriteTag(connName, tagName, value)", "通信",
     "写入 EtherNet/IP PLC 标签。"},
    {"mqttPublish", "mqttPublish(connName, topic, payload)", "通信",
     "通过 MQTT 连接发布消息。"},
    {"httpRequest", "httpRequest(connName, method, path, body, timeoutMs, headers)", "通信",
     "在脚本线程执行 HTTP 请求，返回 {ok,status,body,error}；适合 MES/WMS REST API。"},
    {"httpGet", "httpGet(connName, path, timeoutMs)", "通信",
     "HTTP GET 简写，返回 {ok,status,body,error}。"},
    {"httpPostJson", "httpPostJson(connName, path, jsonBody, timeoutMs, headers)", "通信",
     "HTTP POST JSON 简写，返回 {ok,status,body,error}。"},
    {"aiInfer", "aiInfer(connName, image, options)", "通信",
     "把图像编码后 POST 给外部 AI 推理服务并解析 JSON；options 支持 path/format/quality/payload/imageField/headers/timeoutMs。推理在服务端，本机不含模型。"},
    {"imageToBase64", "imageToBase64(image, format, quality)", "视觉工具",
     "把图像对象编码为 base64（jpeg/png），返回 {ok,base64,format,width,height,byteCount}，供网络传输。"},
    {"sendText", "sendText(connName, text)", "通信",
     "向 TCP/UDP/WebSocket/串口发送文本。"},
    {"receiveText", "receiveText(connName)", "通信",
     "读取并清空连接接收缓存。"},
    {"isConnected", "isConnected(connName)", "通信",
     "查询连接是否已建立。"},
    {"connStatus", "connStatus(connName)", "通信",
     "读取连接状态文本。"},
    {"connectionNames", "connectionNames()", "通信",
     "返回全部连接名称。"},

    {"moveToPoint", "moveToPoint(pointId)", "运动控制",
     "移动到点位库中的指定点位。"},
    {"moveAxes", "moveAxes({axisId: position})", "运动控制",
     "按轴目标位置移动多个轴。"},
    {"homeAxis", "homeAxis(axisId)", "运动控制",
     "单轴回零。"},
    {"homeAll", "homeAll()", "运动控制",
     "全部轴回零。"},
    {"stopMotion", "stopMotion()", "运动控制",
     "停止所有轴运动。"},
    {"motionPositions", "motionPositions()", "运动控制",
     "读取全部轴当前位置。"},

    {"roi", "roi(x, y, width, height)", "视觉参数",
     "生成矩形 ROI 参数对象（像素坐标）；编辑器中的 roi 下划线可点击拖拽设置。"},
    {"lineCaliper", "lineCaliper(x1, y1, x2, y2, width)", "视觉参数",
     "生成直线卡尺参数对象；length/angle 会自动计算，下划线可点击拖拽设置。"},
    {"circleCaliper", "circleCaliper(cx, cy, innerRadius, outerRadius, width)", "视觉参数",
     "生成圆环卡尺参数对象（中心、内外半径、卡尺宽度），下划线可点击拖拽设置。"},
    {"grayStats", "grayStats(image, roi(x, y, w, h))", "视觉工具",
     "计算 ROI 内灰度均值、最小/最大值和标准差。"},
    {"colorStats", "colorStats(image, roi(x, y, w, h))", "视觉工具",
     "统计 ROI 内 RGB 三通道与灰度的均值、极值、标准差。"},
    {"histogram", "histogram(image, roi, \"gray\")", "视觉工具",
     "返回 256 级直方图 bins 及峰值、1%/99% 分位值；channel 可为 gray/r/g/b。"},
    {"otsuThreshold", "otsuThreshold(image, roi)", "视觉工具",
     "用 Otsu 自动计算最佳灰度阈值，结果可直接传给 findBlobs。"},
    {"findBlobs", "findBlobs(image, roi(x,y,w,h), threshold, invert, minArea, maxArea)", "视觉工具",
     "对 ROI 做阈值和连通域分析，返回 blob 中心、外框和面积。"},
    {"thresholdImage", "thresholdImage(image, roi, threshold, invert)", "视觉工具",
     "把 ROI 阈值化成黑白二值图，返回图像对象和前景像素数/比例。"},
    {"morphology", "morphology(image, \"open\", kernelSize, roi)", "视觉工具",
     "对二值图做 erode/dilate/open/close，去除噪点或填补孔洞，返回处理后的图像对象。"},
    {"findBlobsBinary", "findBlobsBinary(image, roi, minArea, maxArea)", "视觉工具",
     "对二值图做连通域分析（>=128 为前景），配合 thresholdImage/morphology 使用。"},
    {"findLine", "findLine(image, lineCaliper(x1,y1,x2,y2,width), gradientThreshold)", "视觉工具",
     "沿直线卡尺扫描灰度梯度并拟合直线，返回斜率、角度、中心和 RMS。"},
    {"findCircle", "findCircle(image, circleCaliper(cx,cy,innerR,outerR,width), gradientThreshold)", "视觉工具",
     "沿圆环卡尺径向扫描并拟合圆，返回圆心、半径和 RMS。"},
    {"createTemplate", "createTemplate(image, roi(x,y,w,h), name)", "视觉工具",
     "从 ROI 创建模板；name 非空时保存到 Templates/<name>.png。"},
    {"loadTemplate", "loadTemplate(name)", "视觉工具",
     "从 Templates 目录加载已保存模板。"},
    {"matchTemplate", "matchTemplate(image, template, searchRoi, threshold)", "视觉工具",
     "在搜索 ROI 内做归一化模板匹配，返回位置、中心坐标和 NCC 分数。"},
    {"compareImages", "compareImages(reference, current, roi, tolerance, maxChangedRatio)", "视觉工具",
     "黄金图对比：reference/current 可为图像对象或图片路径；返回 meanAbsDiff/changedRatio/pass，差异图自动显示。"},
    {"decodeBarcode", "decodeBarcode(image, roi, \"QRCode,Code128\")", "视觉工具",
     "识别第一个条码/二维码，返回文本、格式、位置和字节内容。"},
    {"decodeBarcodes", "decodeBarcodes(image, roi, \"Any\")", "视觉工具",
     "识别多个条码/二维码，支持 QR、DataMatrix、Code128、EAN、PDF417 等。"},
    {"recognizeText", "recognizeText(image, roi, {lang:'eng', psm:6})", "视觉工具",
     "OCR 识别 ROI 内文字，返回全文、置信度和词框。"},
    {"showOverlay", "showOverlay(image, [{type:'line'|'circle'|'rect'|'cross'|'text', ...}])", "视觉工具",
     "把视觉工具结果绘制到图像并显示为结果图。"},
    {"loadImage", "loadImage(path)", "视觉工具",
     "加载本地图片，返回与 capture() 相同结构的图像对象。"},
    {"listImages", "listImages(directory)", "视觉工具",
     "返回目录下 PNG/JPG/BMP/TIFF 图片的绝对路径列表。"},

    {"pixelToMachine", "pixelToMachine(cameraName, pixelX, pixelY)", "标定",
     "把图像像素坐标换算为机械坐标（mm）。"},
    {"mapPixel", "mapPixel(profileName, pixelX, pixelY)", "标定",
     "按指定标定名把像素坐标换算为机械坐标（mm），可在脚本中自由选择标定。"},
    {"pixelToMachineWithAngle", "pixelToMachineWithAngle(cameraName, pixelX, pixelY, angleR)", "标定",
     "按 R 轴角度把像素坐标换算为机械坐标（12 点旋转标定）。"},
    {"calibrationInfo", "calibrationInfo(cameraName)", "标定",
     "读取相机当前标定的模型、点数与残差。"},

    {"raiseEvent", "raiseEvent(event)", "流程与工具",
     "向状态机投递一个事件。"},
    {"delay", "delay(ms)", "流程与工具",
     "阻塞当前脚本指定毫秒数。"},
    {"breakpoint", "breakpoint(label)", "流程与工具",
     "请求执行控制器暂停；操作员继续后从断点处恢复脚本。"},
    {"now", "now()", "流程与工具",
     "返回当前时间戳（毫秒）。"},
    {"offlineGuardReport", "offlineGuardReport()", "流程与工具",
     "离线复测返回 blocked/permitted 次数、最近阻止原因和操作记录。"},
    {"clearOfflineGuardReport", "clearOfflineGuardReport()", "流程与工具",
     "清空离线复测的阻止与允许操作统计。"},
    {"log", "log(message)", "流程与工具",
     "写入一条脚本日志。"}
};
}

ScriptReference::ScriptReference(QObject *parent)
    : QObject(parent)
{
}

QStringList ScriptReference::apiNames()
{
    QStringList names;
    for (const Entry &entry : kEntries)
        names.append(QString::fromLatin1(entry.name));
    return names;
}

QVariantList ScriptReference::functions() const
{
    QVariantList result;
    for (const Entry &entry : kEntries) {
        result.append(QVariantMap{
            {QStringLiteral("name"), QString::fromLatin1(entry.name)},
            {QStringLiteral("signature"), QString::fromLatin1(entry.signature)},
            {QStringLiteral("category"), QString::fromUtf8(entry.category)},
            {QStringLiteral("description"), QString::fromUtf8(entry.description)}
        });
    }
    return result;
}
