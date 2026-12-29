# 连接配置与类型描述符

## 目标与边界

连接页不再由 QML 的逐协议 `if/else` 决定可选类型、表单字段、默认值或校验规则。
每种连接类型由一份描述符声明，核心提供内置协议的基础描述，界面按描述符通用渲染，
后端按同一份描述执行校验和补齐默认值。这样新增字段或未来接入连接 Provider 时，
不需要在主程序中复制一套界面和白名单。

`camera` 仍是连接页中的特殊分支：相机由独立的 `CameraManager` 和相机 Provider
管理，设备列表是运行时枚举结果，不适用普通连接的静态字段表单。

## 描述符契约

`ConnectionManager.connectionTypes` 返回当前构建可用的描述符数组。每个描述符包含：

```json
{
  "type": "acme.plc",
  "label": "Acme PLC",
  "labels": { "zh": "Acme PLC", "en": "Acme PLC" },
  "summary": "{host}:{port}",
  "fields": [
    {
      "key": "host",
      "type": "string",
      "label": "设备地址",
      "labels": { "zh": "设备地址", "en": "Device address" },
      "default": "127.0.0.1",
      "required": true,
      "site": true,
      "runtimeProperty": "host",
      "help": "现场设备地址，不随配方部署包导出"
    },
    {
      "key": "port",
      "type": "number",
      "label": "端口",
      "labels": { "zh": "端口", "en": "Port" },
      "default": 502,
      "min": 1,
      "max": 65535,
      "integer": true,
      "site": true,
      "asset": false
    }
  ]
}
```

支持的字段类型：

| `type` | 用途 | 额外约束 |
| --- | --- | --- |
| `string` | 地址、路径、名称 | `required`、`prefixes`、默认值 |
| `password` | 令牌、口令等敏感值 | 与 `string` 相同，界面按密码输入显示 |
| `number` | 端口、地址、超时等 | `min` / `max`、`integer`、默认值 |
| `boolean` | 自动重连等开关 | 布尔默认值 |
| `select` | 固定能力集合 | `options` 的 `value` 必须匹配，可设置 `editable` |
| `serialPort` | 检测到或手工输入的串口路径 | 必填，可带刷新动作 |

字段的 `secret: true` 表示凭据，`site: true` 表示与安装现场绑定的端点信息。
它们仍保存在本机连接配置和整机配置中；发布配方部署包时，敏感值从包中移除并生成
凭据要求，站点字段从包中移除并生成现场绑定要求。未知字段不会被自动删除或重写。

`asset: true` 表示字段值引用需要随配方打包的文件，默认是 `false`。配方预检和
部署包校验只把连接描述符明确声明为附件的字段当文件路径；其他已知字段即使是
`path`（例如 EtherNet/IP 的 CIP `"1,0"`）也不会被按名称猜测成文件。描述符之外的
扩展字段仍保留旧的附件路径兜底扫描，以免破坏既有自定义配置。

`runtimeProperty` 声明该字段对应连接对象上的运行时属性。没有该键时属性名与
`key` 相同；例如 Modbus TCP 的 `ip` 对应 `ipAddress`，MQTT 的 `keepAlive` 对应
`keepAliveSeconds`。连接页从运行时对象生成配方连接快照时按此映射读取，而不再写
一组协议分支。

## 内置类型

内置描述符保留现有连接行为与默认值：

- 串口：`serial`、`modbusRtu`
- Modbus 与工业协议：`modbusTcp`、`opcua`、`ethernetip`
- 通用网络：`tcp`、`udp`、`websocket`、`http`
- 消息：`mqtt`

`opcua` 和 `ethernetip` 仅在当前构建启用工业协议时出现在
`connectionTypes` 中；后端仍会对禁用类型返回明确错误。Modbus 从站号范围、
串口波特率/数据位/停止位/校验位、WebSocket/OPC UA/HTTP 地址前缀和所有端口范围
都来自描述符，不再由界面和校验器各维护一份。

## 校验与旧接口

`ConnectionManager.validateConnectionParameters(type, params)` 返回结构化结果：

```json
{
  "ok": false,
  "field": "port",
  "code": "range",
  "error": "TCP 端口必须在 1-65535 之间"
}
```

`validateParameters(type, params)` 保留原有“空字符串表示通过”的 QML 接口，内部委托
同一校验器。`normalizeConnectionParameters(type, params)` 补齐字段默认值并保留
所有未知扩展键。`createConnection()` 在创建运行时对象前先规范化并校验，因此脚本、
配方和界面使用同一规则。

设置面板和配方编辑器读取同一组描述符，不再维护逐协议字段表。结构化校验失败由
`field` / `code` 加上描述符中已本地化的字段标签生成界面提示，切换英文时不会把
后端中文模板直接透出。配方校验和 `ApplicationConfig.js` 的参数提取同样按当前
管理器提供的描述符补齐默认值，并把未知扩展字段原样交给 `ConnectionManager`
校验；只有管理器未声明描述符目录的旧替身才交给其 `validateParameters()` 自行
判断类型，不在前端保留另一份协议白名单。

旧的 `createModbusTcp()`、`createModbusRtu()`、`createTcp()` 等显式接口继续可用，
不会破坏现有脚本或测试。

## 配置往返

- 从磁盘载入时，未知顶层键和未知字段都保留在表单的 opaque 区域。
- 表单只覆盖当前描述符声明的已知字段；保存时把已知字段覆盖回原始配置，未知键原样写回。
- 在协议之间切换时只重置新旧描述符声明的字段，不属于任一描述符的扩展键继续保留。
- 配方快照按描述符的 `runtimeProperty` 读取运行时值，并叠加到已保存配置之上；
  未由运行时对象暴露的扩展键不会被快照抹掉。
- 配方校验、恢复、连接列表摘要与端点展示使用同一描述符；新增字段只改描述符和
  运行时实现，不再同步修改页面里的逐协议分支。
- 配方恢复连接时不再使用协议白名单或逐协议字段清单；只要描述符可识别，就按
  `params.type` 创建并保留全部字段。相机配置的行仍由相机管理器的专用流程处理。

## 兼容与扩展

现有 `Connections/*.json` 的扁平 `{ type, ... }` 格式保持兼容，不需要迁移；内置
描述符就是这些字段的正式定义。测试或旧宿主未提供 `connectionTypes` 时，界面使用
与上述契约一致的只读兼容描述符，保证旧调用可加载。

外部协议已经通过 `kind: "connection"` 的可安装 Provider 接入同一目录。插件声明
带命名空间的连接描述符、创建遵守元对象契约的连接对象，并由
`ConnectionManager` 统一处理校验、默认值、运行时状态、配方元数据和热重载。
完整接口、示例和卸载约束见 [`docs/connection-plugins.md`](connection-plugins.md)。
