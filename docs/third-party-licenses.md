# 第三方组件与生产发布摘要

本文用于工程发布检查，不替代正式法律意见。发布前应锁定实际使用的版本，并附上
各项目的许可证原文和必要声明。

| 组件 | 用途 | 许可证 / 注意事项 |
| --- | --- | --- |
| Qt 6 | UI、QML、网络、SQL、串口等 | 开源版通常为 LGPLv3/GPLv3，具体模块以 Qt 安装目录许可证为准；商业闭源分发建议采用 Qt 商业许可，或完整履行 LGPL 动态链接、声明和可替换库义务 |
| ZXing-C++ 2.3.0 | 一维/二维码识别 | Apache-2.0，可商用，需保留版权和许可证声明 |
| Tesseract 5 | OCR 文字识别 | Apache-2.0；语言训练数据可能带有各自的来源和许可说明 |
| Leptonica | Tesseract 图像处理依赖 | BSD-2-Clause |
| open62541 | OPC UA | MPL-2.0，修改其源文件时需公开对应修改 |
| libplctag | EtherNet/IP | MPL-2.0 |
| Aravis | GenICam/GigE 相机 | LGPL-2.1-or-later，动态链接并保留许可证信息 |
| Hikrobot MVS | 海康相机 SDK | 厂商专有许可，按 MVS SDK 发布条款部署；不要把 SDK 二进制提交到本项目仓库 |
| PostgreSQL / libpq | 生产数据存储 | PostgreSQL License，宽松开源许可证 |
| Microsoft Fluent System Icons | 导航、按钮、菜单与弹窗矢量图标（`ui/qml/logic/IconCatalog.js` 收录 24px Regular 路径） | MIT，Copyright (c) 2020 Microsoft Corporation；SVG 取自 FluentPy 仓库 `src/fluentpy/assets/icons/ic_fluent_*_24_regular.svg`，上游为 `microsoft/fluentui-system-icons`，发布时保留 MIT 原文与署名声明 |

## 当前发布建议

- 不要把 Hikrobot MVS、PostgreSQL 安装包或构建产物提交到 Git。
- 产品安装包附带 `LICENSES/` 目录，放入 Qt、ZXing-C++、open62541、libplctag、
  Tesseract、Leptonica、Aravis、PostgreSQL 和 Microsoft Fluent System Icons 的许可证文本。
- Fluent System Icons 的 MIT 原文见上游 `MIT-LICENSE.txt`（可直接引用 FluentPy 仓库的
  `licenses/Microsoft-Fluent-System-Icons-LICENSE.txt`），署名保留 “Copyright (c) 2020
  Microsoft Corporation”；图标路径已内嵌进 `IconCatalog.js`，随二进制一起分发即触发该署名义务。
- Qt 若采用 LGPL 路线，必须保持 Qt 动态库可替换，不静态链接闭源发行，并提供
  获取对应 Qt 源码和重新链接所需的材料。
- ZXing-C++ 当前通过 CMake FetchContent 固定到 `v2.3.0`，生产构建应缓存依赖并
  校验构建清单，避免不同机器拉到不同版本。
