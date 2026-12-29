# 连接 Provider 插件

## 设计边界

相机、算法与连接插件共用插件发现、依赖解析、版本约束、安装回滚和卸载顺序。
连接插件清单使用：

```json
{
  "plugin": true,
  "id": "acme.transport",
  "name": "Acme Transport",
  "kind": "connection",
  "version": "1.2.0",
  "apiVersion": 1,
  "libraryStem": "acmeConnectionPlugin"
}
```

插件实现 `IConnectionProvider`：

```cpp
#include "plugin_api/ConnectionPluginApi.h"

class AcmeConnectionPlugin : public QObject, public IConnectionProvider
{
    Q_OBJECT
    Q_PLUGIN_METADATA(IID MACHINEVISION_CONNECTION_PROVIDER_IID
                      FILE "acme.plugin.json")
    Q_INTERFACES(IConnectionProvider)

public:
    QVariantMap metadata() const override;
    QVariantList connectionDescriptors() const override;
    QVariantMap createConnection(const QString &instanceName,
                                 const QString &type,
                                 const QVariantMap &params) override;
    void destroyConnection(QObject *connection) override;
    QString lastError() const override;
};
```

内置协议继续由主程序提供，外部 Provider 只追加新类型，不改写内置描述符。
原生插件代码与应用拥有相同进程权限，不是安全沙箱；安装来源与权限控制仍由插件
管理页和 `AuthManager` 负责。

## 类型与描述符

Provider ID 是连接类型的命名空间。外部类型必须是
`<providerId>/<local-type>`，例如插件 `acme.transport` 可以声明
`acme.transport/serial-bridge`。这条规则保证内置类型和不同插件之间不会出现
工厂归属冲突；同一 Provider 内重复声明、命名空间外类型和非法字段会令该 Provider
退出连接目录并显示具体错误。

`connectionDescriptors()` 返回与 `docs/connections.md` 相同的描述符数组。核心会
校验并补全：

- `type`、`label` / 双语 `labels`、`summary` 与 `providerId`；
- `fields` 内的 `key`、`type`、标签、默认值，以及 `required`、`editable`、
  `refreshable`、`secret`、`site`、`asset`、`integer`；
- `min` / `max`、`prefixes`、`suggestions`、`options`、`runtimeProperty`、
  `help` 与 `tooltip`；
- 由主程序写入且不可由插件伪造的 `providerVersion`。

字段 key 必须匹配 `[A-Za-z_][A-Za-z0-9_]*`，并且不能使用连接条目自身的保留键
`type`、`name`、`providerId`、`pluginId`、`providerVersion`、`pluginVersion`、
`autoConnect`、`createdAt`、`connected`、`statusText` 或 `connectionType`。
`runtimeProperty` 也不能使用连接对象契约保留的 `name`、`connected`、
`statusText`、`connectionType`，避免声明字段在运行时快照中覆盖系统状态。
描述符和字段中的未知元数据会保留，供后续工具使用。

`ConnectionManager.normalizeConnectionParameters()` 只补描述符声明的缺失默认值，
不删除或改写未知参数。未知参数会完整传给 `createConnection()`，Provider 可以
自行解释或继续透传；版本升级后新增的字段也不需要主程序发布白名单。

## 连接对象契约

Provider 创建的对象不要求继承主程序的 `AbstractConnection`，避免把内部 C++ 类
ABI 暴露给插件。它必须是连接管理器所在 GUI 线程的 `QObject`，并通过元对象暴露：

| 成员 | 要求 |
| --- | --- |
| 属性 `name` | `QString`，等于传给工厂的 `instanceName` |
| 属性 `connected` | `bool`，在线状态 |
| 属性 `statusText` | `QString`，界面状态文本 |
| 属性 `connectionType` | `QString`，等于创建时的完整连接类型 |
| 信号 | `nameChanged()`、`connectedChanged()`、`statusTextChanged()` |
| 可调用方法 | `connect()`、`disconnect()` |

协议专有的读写方法继续以 `Q_INVOKABLE` 暴露在同一对象上，脚本、IO 路由和状态机
可以通过动态调用使用，不需要经过一层会隐藏扩展方法的通用适配器。

`createConnection()` 返回：

```cpp
return {
    {QStringLiteral("ok"), true},
    {QStringLiteral("connection"), QVariant::fromValue<QObject *>(connection)}
};
```

失败时返回 `ok=false` 和 `error`；没有 `error` 时核心回退到 `lastError()`。
对象不符合契约时，核心立即调用 `destroyConnection()` 并把创建报告为失败。

## 创建与同步销毁

`destroyConnection(QObject *)` 必须在调用线程**同步完成销毁**，不能只安排
`deleteLater()` 或把对象交给一个未决任务。插件可能在调用返回后立即被卸载，
延迟析构会继续执行已经不属于进程映像的虚函数和元对象代码。

插件管理器记录每个 Provider 创建的对象：

- `ConnectionManager.removeConnection()` 或 Provider 重载信号到达时，先同步销毁
  插件连接，再更新设备列表；
- 热重载和移除插件按依赖方优先顺序释放对象；销毁后仍有对象存活时拒绝卸载动态库，
  保留 loader 并给出明确错误；
- 控件销毁或 Provider 自身提前销毁对象时，`QPointer` 与 `QObject::destroyed`
  会清理两侧目录，连接管理器不会保存悬空指针。

`ConnectionManager` 以 `Qt::DirectConnection` 接收 `pluginsAboutToReload`，所以
连接实例先从目录移除，插件库随后才进入卸载流程。实际 Provider 若声明自己负责
跨线程对象，必须仍遵守“此接口返回时对象已不再可访问”的同步约束。

## Provider 元数据与配方

连接描述符包含 `providerId` 和 `providerVersion`。连接参数规范化时这两个值由
系统写入；`providerId`、`providerVersion`、legacy `pluginId` / `pluginVersion`
只属于系统元数据，不进入扩展表单，切回内置协议时会全部移除。用户字段和未知
扩展参数不受影响。

整机配方采集运行时连接时会按描述符读取已声明属性，再叠加标量扩展属性。
`parameters`、`parameterSchema` 等聚合对象不会整包复制到连接条目；否则同一份
站点地址或密钥会同时出现在顶层字段与嵌套属性中，绕过字段级脱敏。部署时，连接
顶层继续使用旧的兼容站点规则，`parameters` 镜像只清理其直接子字段中由描述符
声明为 `site: true` 的项；未知顶层扩展，以及 `parameters` 内任意未知对象或
数组的后代字段都原样保留，不按同名键猜测。描述符明确声明为附件的字段路径仍会
纳入扫描和改写。

外部连接进入整机配方后：

- 配方依赖自动增加 `kind=connection` 的 Provider 和记录版本；
- 遗留配置缺少 Provider 身份时，从完整类型前缀推断 Provider ID；
- 描述符 `secret` 字段由凭据脱敏链接管，`site` 字段进入现场绑定，`asset` 字段
  进入附件扫描和路径改写；
- Provider 缺失或版本不满足时，配方预检与部署包检查阻断加载；导出部署包时，
  若连接没有可用描述符且包含无法判定敏感性的字符串参数，也会在写入前阻断，
  不按字段名猜测后冒险打包。只有数值、布尔等不含字符串的旧连接仍可导出；
- 未知参数始终保存在配方与部署包中，即使当前机器没有安装对应 Provider。

连接、相机和算法可以在同一配方中引用同一个 Provider；依赖清单会合并其
`requiredBy` 与 `kind`，版本冲突仍按现有规则显式报告。

## 示例与验证

`plugins/example_connection/` 是只用于开发与测试的最小 Provider。它声明一个
`example.connection/demo` 类型，覆盖文本、密码、数字、下拉、布尔、附件字段，
对象自身不继承 `AbstractConnection`。测试覆盖：

- 清单发现、加载、类型目录、默认值与未知参数；
- 契约检查、连接/断开信号、同步销毁和对象所有权；
- 重载与析构顺序、依赖与版本、非法描述符隔离；
- 外部字段的脱敏、站点绑定、附件打包和部署依赖。

增加真实协议时，复制示例目录并替换 Provider ID、类型命名空间、描述符与连接
对象实现即可；不需要修改 `ConnectionManager` 的连接类型工厂，也不需要新增 QML
表单分支。
