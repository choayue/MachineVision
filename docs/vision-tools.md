# 内置视觉工具

这些工具直接使用 `capture()` / `captureWithParams()` 返回的图像对象，不需要额外算法插件。

## 算法实例（lineFind / circleFind）

`AlgorithmManager.algorithmTypes()` 内置 `lineFind` 和 `circleFind` 两种真实视觉算法。
它们与脚本 `findLine` / `findCircle` 共用同一套梯度卡尺、直线拟合和圆拟合内核，
也可以通过整机配方保存 `caliper` 与 `gradientThreshold` 参数。

```javascript
createAlgorithm("直线查找", "lineFind", {
  caliper: lineCaliper(60, 77, 300, 161, 30),
  gradientThreshold: 20
});
createAlgorithm("圆查找", "circleFind", {
  caliper: circleCaliper(320, 240, 35, 75, 10),
  gradientThreshold: 20
});

var img = loadImage("/path/to/part.png");
var line = callProcess("直线查找", { image: img });
var circle = callProcess("圆查找", { image: img });
// 也可以在调用时覆盖卡尺：{ image: img, caliper: lineCaliper(...) }
// 或直接传离线图像路径：{ imagePath: "/path/to/part.png" }
```

直线结果包含 `ok / angle / slope / cx / cy / rms / edgeCount`，圆结果包含
`ok / cx / cy / radius / rms / edgeCount`。图像没有达到 `gradientThreshold` 的有效
边缘时返回 `ok:false` 和明确的 `error`，不会伪造检测结果。

## 灰度统计

```javascript
var img = capture("camera1");
var stats = grayStats(img, roi(100, 80, 320, 240));
// stats.mean / min / max / stddev / pixelCount
```

## 颜色统计 / 直方图 / 自动阈值

```javascript
var color = colorStats(img, roi(0, 0, 640, 480));
// color.meanR/G/B/Gray、minR/G/B、maxR/G/B、stddevR/G/B

var hist = histogram(img, roi(0, 0, 640, 480), "gray");
// hist.bins[256]、peakValue、peakCount、lowPercentile、highPercentile

var auto = otsuThreshold(img, roi(0, 0, 640, 480));
var blobs = findBlobs(img, roi(0, 0, 640, 480), auto.threshold, false, 80, 20000);
```

`histogram` 的 channel 可选 `gray`（默认）、`r`、`g`、`b`；1%/99% 分位值适合快速
判断曝光是否过亮或过暗。`otsuThreshold` 返回两电平图像的最佳分割阈值，可直接传给
`findBlobs`，省去手动调阈值。

## Blob

```javascript
var blobs = findBlobs(img, roi(100, 80, 320, 240),
                      128, false, 80, 20000);
// blobs.blobs[]: x/y/width/height/cx/cy/area
```

## 二值处理链（阈值 → 形态学 → 连通域）

需要更稳的 Blob 检测时，可以显式走二值流水线：

```javascript
var t = otsuThreshold(img, roi(0, 0, 640, 480));
var bin = thresholdImage(img, roi(0, 0, 640, 480), t.threshold, false);
var clean = morphology(bin, "open", 3, roi(0, 0, 640, 480));   // 去噪点
var blobs = findBlobsBinary(clean, roi(0, 0, 640, 480), 80, 20000);
```

- `thresholdImage` 返回二值图像对象（前景 255 / 背景 0）及 foregroundCount/foregroundRatio。
- `morphology` 支持 erode/dilate/open/close，kernelSize 取 3/5/7…；open 去噪点，close 填孔洞。
- `findBlobsBinary` 把 >=128 视为前景，blob 输出与 findBlobs 一致。
- 二值图可直接 `showResult(bin)` 查看。

## 直线卡尺

```javascript
var line = findLine(img,
                    lineCaliper(100, 200, 700, 300, 40),
                    20);
// line.slope / angle / cx / cy / rms / edgeCount
```

## 圆卡尺

```javascript
var circle = findCircle(img,
                        circleCaliper(320, 240, 40, 120, 20),
                        20);
// circle.cx / cy / radius / rms / edgeCount
```

脚本编辑器中点击带下划线的 `roi` / `lineCaliper` / `circleCaliper` 可直接拖拽设置参数。

脚本页的“视觉工具台”可以切换 `grayStats`、`findBlobs`、直线/圆卡尺、模板匹配和
条码识别，在图像上调整 ROI/卡尺，设置阈值后直接运行并查看返回 JSON。确认后点击
“插入脚本”会把当前参数对应的脚本代码插回编辑器。

## 脚本组合

本应用采用脚本优先的工具组织方式，不提供可视化流程编排。单个工具可以在“视觉
工具台”中调参和验证，确认后插入对应代码；多个工具的执行顺序、条件分支、循环、
重试、异常处理和步骤之间的数据变换全部由 JavaScript 直接表达。这样复杂逻辑只有
一套源码事实来源，也便于版本历史、查找替换和现场排障。

例如，把阈值、形态学与 Blob 分析组合起来：

```javascript
var img = captureWithParams("camera1", { exposureTimeUs: 3000, gain: 0 });
var area = roi(0, 0, img.width, img.height);
var auto = otsuThreshold(img, area);
var binary = thresholdImage(img, area, auto.threshold, false);
var clean = morphology(binary, "open", 3, area);
var blobs = findBlobsBinary(clean, area, 80, 20000);

for (var i = 0; i < blobs.count; ++i) {
    var blob = blobs.blobs[i];
    addInspectionItem("Blob " + (i + 1), blob.area, "px²", blob.area >= 120);
}
setVerdict(blobs.count === 3 ? "OK" : "NG");
```

## 脚本控制台

脚本页底部控制台会显示：

- `log()` / `print()` 输出
- 脚本错误和行号
- 执行耗时、OK/NG 判定
- 脚本返回值 JSON
- 结果图路径

控制台可清空和隐藏。复杂分支、循环、重试、IO 等待和异常处理应继续写在脚本中，
控制台用于观察脚本执行，而不是把脚本转换成固定连线。

## 窗口脚本输出生产字段

由状态机驱动、且处于当前工件周期内的窗口脚本，可以在返回对象里用 `fields`
显式提供生产记录模板字段：

```javascript
var fields = {}
fields["measurement.diameter_mm"] = circle.radius * 2
fields["appearance.grade"] = ok ? "A" : "NG"

return {
    ok: ok,
    verdict: ok ? "ok" : "ng",
    fields: fields
}
```

- 只有返回对象的 `fields` 普通对象会被读取；普通返回值、`setResult()` 和全局变量
  不会被猜成生产字段，避免调试图数据误入账本。
- 字段名会去除首尾空白，空键和 `__proto__` 会被丢弃；字段值不做隐式类型转换。
- 同一字段的优先级是：周期/事件显式字段 > 窗口脚本 `fields` > 运行开始时
  `record.*` 全局变量快照。
- 字段名、类型、必填项和取值范围仍由锁定模板校验；未知字段或非法值会被账本拒绝，
  不会静默落库。字段必须与配方所选模板中的定义一致。
- 独立运行窗口脚本、离线复测和没有活动工件周期的采集任务不写生产记录；它们可以
  继续使用脚本返回值或控制台查看结果。

“检查”按钮只编译脚本，不执行用户代码。语法错误会显示调整后的行号、列号和
QJSEngine 错误栈；正确脚本显示“语法检查通过”。

运行时错误同样包含行号、列号和可用的 JS 调用栈，嵌套函数错误可以直接在
控制台看到调用链。

错误产生后，控制台标题会出现“定位错误 L行:列”，点击即可滚动并选中对应行，
行号栏同时以 `!` 标记错误位置。编辑器顶部会显示“未保存”状态，载入脚本、
载入历史版本或关闭窗口脚本前，若有修改会先要求确认。常用快捷键为 `F5` 执行、
`Shift+F5` 停止、`F6` 仅检查、`F7` 切换当前光标行断点。变量抽屉点击条目可查看
完整格式化值并复制。

控制台标题栏的“运行记录”保留当前编辑器会话最近 10 次执行，汇总平均/最快/最慢
耗时和成功/失败次数。点击任意记录可把判定、结果摘要或错误重新写入控制台；有错误
行列时自动定位到源码。每次执行还会记录各全局 API 的调用次数与总耗时，并在记录中
显示耗时最高的功能摘要；选择记录后控制台输出完整 top 5 剖面，用于区分采图、
OCR、匹配、通信等环节的性能瓶颈。剖面对失败执行同样有效，只统计出错前已经发生的
调用，下一次执行前自动清零。

## 历史图像离线复测

生产数据查询页的“查看图像”会切换到内容区的图像浏览页。选中追溯图像后，点击“工具复测”
可在单工具视觉工具台中重新调参、运行并查看结果；复测使用独立临时脚本引擎，
不会覆盖运行看板中的窗口脚本和结果图。

也可以在“窗口脚本”下拉框选择 `Scripts/` 中已保存的窗口脚本（自动排除
`global.js`，`algo*.js` 优先），再点击“脚本复测”。此时会在独立临时引擎中复跑整段
脚本，并只把当前追溯图像作为 `inputImagePath` 交给脚本；脚本仍可使用
`inputImage` 读取该图像。单图模式不会扫描同目录下的其他图片，且必须先点击“开始”，
让工程师确认脚本中的运动、IO 或通信命令后再执行。复测结果只显示在复测弹层中，不写回
运行看板、配方或生产数据；离开图像浏览页后自动回收临时引擎。

脚本可以使用：

```javascript
breakpoint("扫码前检查")
```

该函数会请求执行控制器暂停，操作员点击“继续”后从断点位置恢复。它只在执行控制器
处于运行/暂停状态时有效；执行已停止时会返回失败，不会伪造继续状态。

断点作为可见语句保存在源码中。脚本页支持保存/载入 `Scripts/global.js`，因此
断点会随脚本一起持久化。点击行号可插入或删除断点；“断点”菜单提供断点列表、
行跳转和清除全部断点。

“变量”抽屉显示脚本执行后的全局变量快照。快照只保留基础类型和小型对象/数组，
会过滤内置对象、`image`、`inputImage`、像素数据和内部临时变量，避免把大图像
复制到 UI。

## 模板匹配

```javascript
var template = createTemplate(img, roi(100, 100, 80, 80), "mark-a");
// 第二个参数传 '' 时只创建内存模板，不保存文件

var found = matchTemplate(img, template, roi(0, 0, 640, 480), 0.8);
// found.ok / x / y / cx / cy / score

// 后续可以直接按名称加载
var saved = loadTemplate("mark-a");
var found2 = matchTemplate(img, saved, roi(0, 0, 640, 480), 0.8);
```

模板文件保存在 `Templates/<name>.png`，名称会过滤为安全文件名。

## 条码 / 二维码

条码识别基于 ZXing-C++（Apache-2.0），支持 QR Code、Data Matrix、Code 128、
Code 39、EAN/UPC、ITF、PDF417、Aztec 等常见工业格式。

```javascript
var img = captureWithParams("camera1", { exposureTimeUs: 3000, gain: 0 });

// 只识别第一个码，适合扫码枪工位
var code = decodeBarcode(img, roi(100, 80, 500, 320), "QRCode,DataMatrix,Code128");
if (code.ok) {
    addInspectionItem("条码", code.text, "", true);
    setResult("barcode.text", code.text);
}

// 识别画面中的多个码
var all = decodeBarcodes(img, roi(0, 0, img.width, img.height), "Any");
for (var i = 0; i < all.count; ++i) {
    log(all.barcodes[i].format + ": " + all.barcodes[i].text);
}
```

返回字段包括 `text`、`format`、`contentType`、`ecLevel`、`orientation`、
`points` 和 `box`。`bytesBase64` 可用于保留二进制内容。构建时默认启用，
离线构建可加 `-DMACHINEVISION_WITH_ZXING=OFF` 关闭。

## OCR 文字识别

OCR 使用本机安装的 Tesseract 5。构建时通过 `pkg-config` 自动发现，视觉工具台
提供 ROI、语言和页面模式设置。

```javascript
var img = capture("camera1");
var ocr = recognizeText(img, roi(100, 80, 500, 160), {
    lang: "eng",       // 例如 eng、chi_sim；当天语言包必须存在于 tessdata
    psm: 7,            // 7 = 单行文本
    whitelist: "0123456789-"
});

if (ocr.ok) {
    addInspectionItem("OCR", ocr.text, "", true);
    setResult("ocr.text", ocr.text);
}
// ocr.text / confidence / words[] / words[].box
```

语言包目录可通过 `MACHINEVISION_TESSDATA_PREFIX` 或 `TESSDATA_PREFIX` 指定。
离线构建可加 `-DMACHINEVISION_WITH_TESSERACT=OFF` 关闭。中文识别需要安装
`chi_sim` 等语言数据，不能只安装 Tesseract 主库。

## 结果叠加

视觉工具结果可以直接画在结果图上：

```javascript
var found = findCircle(img, circleCaliper(320, 240, 40, 120, 20), 20);
showOverlay(img, [
    { type: "circle", cx: found.cx, cy: found.cy, radius: found.radius },
    { type: "cross", x: found.cx, y: found.cy },
    { type: "text", x: found.cx + 12, y: found.cy - 12,
      text: "R=" + found.radius.toFixed(2), size: 14 }
]);
```

支持的图元：

- `line`: `x1/y1/x2/y2`
- `rect` / `roi`: `x/y/width/height`
- `circle`: `cx/cy/radius`
- `cross`: `x/y/size`
- `text`: `x/y/text/size`
- 通用：`color`（CSS 颜色）和 `width`（线宽）

## 黄金图对比

`compareImages` 用于"标准样品 vs 当前样品"的有无/异物检测：参考图可以是
`loadImage()` 的图像对象，也可以直接给本地图片路径。

```javascript
var img = capture("camera1");
var diff = compareImages("Templates/golden.png", img,
                         roi(0, 0, img.width, img.height), 20, 0.01);
if (diff.ok) {
    addInspectionItem("差异比例", (diff.changedRatio * 100).toFixed(2), "%", diff.pass);
    if (!diff.pass) setVerdict("NG");
}
```

参数与返回：

- `tolerance`：单像素灰度差容差（默认 20），低于容差的噪声不计为差异。
- `maxChangedRatio`：允许的最大差异像素比例（默认 0.01 = 1%），
  `pass = changedRatio <= maxChangedRatio`。
- 返回 `meanAbsDiff` / `maxDiff` / `changedPixels` / `changedRatio` / `pass` /
  `pixelCount` / `roi` / `diffImagePath`。
- 差异可视化（参考图为底、超差像素标红）自动写入结果图并显示在图像窗口。
- 两图尺寸必须一致；不一致时返回错误，提示先用 `matchTemplate` 对齐。

## 离线图片批量处理

脚本页“批量图片”会按目录逐张执行当前脚本。每张图自动注入：

- `inputImage`：已经通过 `loadImage()` 载入的当前图片。
- `inputImagePath`：当前图片绝对路径。
- `inputImageName`：当前文件名。
- `batchIndex` / `batchCount`：当前序号和总图片数。

批量结果表显示执行状态、脚本判定、耗时、错误或返回值；脚本设置的结果图可以
直接打开。停止按钮会中断当前图片脚本，并结束本批次。

无需相机即可读取本地图片并循环处理：

```javascript
var files = listImages("/path/to/images");
var okCount = 0;
for (var i = 0; i < files.length; ++i) {
    var img = loadImage(files[i]);
    var stats = grayStats(img, roi(0, 0, img.width, img.height));
    if (stats.mean > 100)
        ++okCount;
}
setResult("offline.okCount", okCount);
```

可以组合 `loadImage`、`grayStats`、`findBlobs`、`findLine`、`findCircle`、
`matchTemplate`、`decodeBarcode` 和 `showOverlay` 做离线回放与批量验证。

## MES / REST 上传

`http` 连接可在脚本工作线程内直接请求，不会阻塞 UI：

```javascript
var response = httpPostJson("mes", "/api/inspection/upload", JSON.stringify({
    productCode: "P-100",
    verdict: "OK",
    imagePath: resultImagePath
}), 3000, {
    "Authorization": "Bearer " + mesToken
})

if (!response.ok)
    log("MES 上传失败：" + response.error)
```

返回值为 `{ok, status, body, error}`。`httpGet(conn, path, timeoutMs)` 和
`httpRequest(conn, method, path, body, timeoutMs, headers)` 同样可用；headers 是
键值对象，例如 `Authorization`、`X-Api-Key`。HTTP 请求在脚本线程等待，如果脚本被迫
在主线程执行会直接返回错误，避免卡住界面。

## AI 推理（网络服务）

本软件不内嵌任何推理运行时或模型，AI 推理统一交给外部网络服务。软件只负责：
图像编码 → POST → 解析 JSON 结果。服务契约由你自己的 AI 服务定义。

基础原语 `imageToBase64(image, format, quality)` 把脚本图像编码成可传输的 base64：

```javascript
var enc = imageToBase64(img, "jpeg", 90);
// enc = { ok, base64, format, width, height, byteCount }
```

常用封装 `aiInfer(connName, image, options)`：

```javascript
var ai = aiInfer("ai", img, {
    path: "/predict",              // 默认 /predict
    format: "jpeg",                // jpeg / png
    quality: 90,
    imageField: "image",           // 请求体里 base64 的字段名
    payload: { model: "defect-v2", threshold: 0.5 },  // 额外字段
    headers: { "Authorization": "Bearer " + token },
    timeoutMs: 3000
});

if (ai.ok && ai.result.verdict === "OK") {
    addInspectionItem("AI", ai.result.score, "", true);
} else {
    addInspectionItem("AI", ai.result.score, "", false);
    setVerdict("NG");
}
```

`aiInfer` 的返回值：

- `ok` / `status` / `error`：HTTP 层结果。
- `result`：服务端 JSON 自动解析后的对象（非 JSON 时为空对象）。
- `raw`：原始响应文本。

服务端返回检测框时，脚本可以映射到 `showOverlay`：

```javascript
var ai = aiInfer("ai", img, { path: "/v1/detect", payload: { model: "defect-v2" } });
if (ai.ok) {
    var primitives = [];
    for (var i = 0; i < ai.result.boxes.length; ++i) {
        var b = ai.result.boxes[i];
        primitives.push({ type: "rect", x: b.x, y: b.y, width: b.w, height: b.h });
        primitives.push({ type: "text", x: b.x, y: b.y - 4, text: b.label, size: 12 });
    }
    showOverlay(img, primitives);
}
```

`aiInfer` 在脚本工作线程内等待响应，不阻塞 UI；如果在主线程执行会直接报错。
服务地址、鉴权、超时通过已有 `http` 连接和 `headers` 配置，不在软件内保存模型。
