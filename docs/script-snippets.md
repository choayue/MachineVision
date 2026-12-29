# 脚本片段库

脚本片段库用于整理可复用的独立代码，例如区域灰度统计、条码识别判定、MES 上报、
PLC 结果写入或公共函数。片段保存在本机脚本目录，可在全局脚本和任意图像脚本之间
直接复用。

## 使用方式

1. 在脚本编辑器中选中一段独立代码，点击工具栏的「片段库」。
2. 点击「保存所选」，填写名称、分类（可选）、说明（可选），确认代码后保存。
   没有选中代码时，可在片段库中点击「新建片段」直接粘贴代码。
3. 打开目标脚本，点击「片段库」，按名称、分类、说明或代码搜索片段。
4. 选中片段后可预览带语法高亮的代码，并选择「插入」或「复制」：
   - 「插入」会替换当前选中文本；光标不在文件开头时自动补一个换行，并关闭片段库。
   - 「复制」将完整代码写入剪贴板，保留当前编辑器内容。
5. 片段库中可随时「编辑」或「删除」片段，删除前会二次确认。

全局脚本页与图像脚本（窗口脚本）共用同一套片段库，因此在一个脚本里整理好的片段
可以直接插入到另一个脚本中。

## 存储格式

每个片段单独保存为 `<Scripts>/snippets/<id>.json`，使用 `QSaveFile` 原子写入：

```json
{
  "version": 1,
  "id": "8f0c2d6e-4a1b-4c5d-9e7f-1a2b3c4d5e6f",
  "name": "区域灰度统计",
  "category": "图像检测",
  "description": "统计 ROI 灰度",
  "code": "function inspect(img) {\n    return grayStats(img, roi(0, 0, 20, 20))\n}",
  "updatedAt": "2026-12-16T14:20:00.000Z"
}
```

- `id` 仅允许字母、数字、`_`、`-`，长度不超过 80；新建时使用无花括号 UUID。
- 名称和代码不能为空；名称忽略大小写查重，编辑时保留自身。
- 未知版本、字段缺失、`id` 与文件名不一致或 JSON 损坏的片段文件会被跳过。
- 列表按 `updatedAt` 倒序，同一时间按名称（忽略大小写）排序。

## QML 接口

`ScriptSnippetStore` 注册为 QML 元素 `ScriptSnippetStore`：

| 成员 | 说明 |
| --- | --- |
| `snippets()` | 读取磁盘并返回片段数组，元素包含 `id` / `name` / `category` / `description` / `code` / `updatedAt` |
| `saveSnippet(map)` | 保存片段，返回 `{ ok, id, error }`；`error` 为 `nameRequired`、`codeRequired`、`duplicateName`、`invalidId`、`notFound` 或 `writeFailed` |
| `removeSnippet(id)` | 删除指定片段，返回是否成功 |
| `refresh()` | 递增 `revision`，通知界面重新读取磁盘 |
| `snippetsDir()` | 返回当前片段目录，并确保目录存在 |
| `revision` | 数据变更通知属性 |

界面由 `ScriptSnippetLibraryDialog.qml` 组合 `ScriptSnippetListPanel.qml`、
`ScriptSnippetDetailPanel.qml` 与 `ScriptSnippetEditorDialog.qml`，
`ScriptPage.qml` 在工具栏暴露「片段库」入口并负责把选中文本传入、把片段插回编辑器。

## 测试

```bash
./build/machinevisionTests ScriptSnippetStoreTest
QT_QPA_PLATFORM=offscreen ./build/machinevisionTests ScriptPageInputTest
```

`ScriptSnippetStoreTest` 覆盖建库、更新、名称冲突、非法 ID、损坏文件跳过、排序与写入
失败；`ScriptPageInputTest` 覆盖从选中文本保存、跨脚本插入、复制、编辑与删除的完整
交互链路。
