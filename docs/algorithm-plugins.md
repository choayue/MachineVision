# 算法插件

算法插件与相机插件使用同一套进程级插件发现机制，但实现 `IAlgorithmProvider`，
清单中的 `kind` 为 `algorithm`。

## 接口

```cpp
class IAlgorithmProvider
{
public:
    virtual QVariantMap metadata() const = 0;
    virtual QStringList algorithmTypes() const = 0;
    virtual QVariantMap createAlgorithm(const QString &instanceName,
                                        const QString &type,
                                        const QVariantMap &config) = 0;
    virtual void destroyAlgorithm(QObject *algorithm) = 0;
    virtual QString lastError() const { return {}; }
};
```

`createAlgorithm()` 返回：

```cpp
{ "ok": true, "algorithm": QObject* }
```

算法对象必须暴露：

- 属性：`name`、`algorithmType`
- 方法：`process(QVariantMap) -> QVariantMap`

## 清单

```json
{
  "plugin": true,
  "id": "example.algorithm",
  "name": "Example Algorithm Provider",
  "kind": "algorithm",
  "version": "0.1.0",
  "apiVersion": 1,
  "libraryStem": "exampleAlgorithmPlugin"
}
```

插件库、清单和同目录依赖必须放在同一个目录中。

## 依赖声明与版本约束

相机插件和算法插件共用同一套依赖解析器。清单可用可选的 `dependencies`
数组声明其他已安装插件；最多 64 项，每项可以使用插件 ID 字符串简写，也可以使用
对象描述：

```json
{
  "dependencies": [
    "acme.runtime",
    {
      "id": "acme.ocr.runtime",
      "minVersion": "1.4",
      "maxVersion": "2.0",
      "optional": false,
      "channel": "stable",
      "vendorMetadata": { "profile": "field" }
    }
  ]
}
```

- `version` 表示精确版本；`minVersion` / `maxVersion` 表示包含边界的范围。
  精确版本不能和范围字段混用，`minVersion` 不能高于 `maxVersion`。
- 版本由点分隔的 1–8 段十进制整数组成，每段不超过 `2147483647`，总长不超过
  32 个字符。比较逐段按数值进行，缺失段补 0，因此 `1.2` 与 `1.2.0` 等价；
  它不是带预发布标识的 SemVer。
- `optional: true` 只在依赖**未安装**时不阻塞当前插件。依赖已经安装但版本
  不满足、声明无效，或依赖自身不可用时，当前插件仍进入阻塞状态，避免静默使用
  不兼容的已安装依赖。
- 除标准字段外的扩展字段会原样出现在依赖报告中，供插件作者或未来界面读取。
  依赖声明只描述约束，不会下载、升级或执行任意代码。

依赖报告的每项包含 `id`、`optional`、版本字段、`installedVersion`、
`installedStatus`、`status`、`blocking` 与 `message`。状态包括：

| 状态 | 含义 |
| --- | --- |
| `satisfied` | 已安装版本满足声明 |
| `missing` | 必需依赖未安装 |
| `optional-missing` | 可选依赖未安装，不阻塞 |
| `version-mismatch` | 已安装版本或版本规格不满足 |
| `unavailable` | 依赖存在但被自身依赖阻塞（传递阻塞） |
| `cycle` | 自依赖或依赖环 |
| `invalid` | 其他声明无效但版本本身匹配的情况 |

缺少必需依赖、版本不匹配、重复/非法声明、自依赖和循环依赖都会使插件进入
`blocked` 状态；阻塞插件不会加载动态库。加载插件时先递归加载满足的依赖，任一
必需加载步骤失败则不创建当前 provider。卸载时按依赖方优先、被依赖方在后的顺序
释放动态库。

`dependents` 保留依赖当前插件的稳定 ID 列表；`dependentRelations` 同时给出
结构化的 `{ id, optional, version?, minVersion?, maxVersion? }`，界面据此区分
必需依赖方和可选依赖方。只要仍有其他插件把当前插件声明为必需依赖，就不能移除；
仅有可选依赖方时允许移除，依赖方会转为 `optional-missing`。

## 安装与移除

在应用“系统 → 插件管理”页面点击“添加插件”，选择包含清单和动态库的插件目录，
应用会把整个目录复制到用户插件目录并重新加载插件。用户插件目录按以下顺序确定：

1. `MACHINEVISION_USER_PLUGIN_PATH`
2. `$MACHINEVISION_BASE_DIR/Plugins`
3. 应用数据目录下的 `plugins`

安装前会拒绝与用户插件目录互相包含的源目录，并拒绝源目录内的符号链接或特殊
文件，避免复制时跟随链接形成递归或越界访问。复制后若新插件因直接或传递依赖
阻塞，安装会删除目标目录并重新扫描回滚；只有依赖满足的插件才会报告安装成功。

用户安装的插件可在同一页面查看算法类型并移除；随应用部署在 `MACHINEVISION_PLUGIN_PATH`、
macOS `Contents/PlugIns/MachineVision` 或 Windows/Linux `plugins` 目录中的插件为只读
来源，不能从界面移除。

安装、移除或点击“重新加载”都会卸载当前全部插件，并释放由插件创建的相机和算法
实例；内置算法不受影响。插件重新加载后，脚本可通过 `createAlgorithm()` 重新创建
算法实例，整机配方在载入时也会按记录的算法类型恢复插件算法。

开发或临时联调仍可通过 `MACHINEVISION_PLUGIN_PATH` 追加扫描目录，多个目录使用
平台路径分隔符。

## 脚本使用

```javascript
var types = algorithmTypes()
createAlgorithm("阈值判定", "threshold", { threshold: 128 })
var result = callProcess("阈值判定", { value: 160 })
var imageResult = callProcess("阈值判定", {
  image: loadImage("/path/to/image.png"),
  roi: roi(0, 0, 640, 480)
})
removeAlgorithm("阈值判定")
```

插件算法会进入整机配方保存/恢复。算法对象上所有可写 Q_PROPERTY 会通过
`algorithmConfiguration()` 自动采集，并在配方恢复时重新应用；`process()` 内需要
持久化的参数应按 Q_PROPERTY 暴露，便于配方切换和现场调试。

`callProcess()` 会把输入中的 `image` 从脚本图像对象转换成 `QImage` 后再交给插件。
插件可以直接处理 `input["image"].value<QImage>()`，ROI 等普通参数仍在同一个
`QVariantMap` 中传递。
