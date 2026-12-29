pragma ComponentBehavior: Bound

import QtQuick
import com.lcy.language
import com.lcy.theme
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import com.lcy.authManager
import "../components"
import "../dialogs"
import "../logic/ApplicationConfig.js" as ApplicationConfig
import "../logic/ExportUtils.js" as ExportUtils

Item {
    id: root

    signal recipeApplied(string recipeName, string productCode)
    signal recipeSaved()

    property var recipeMgr: null
    property bool executionActive: false
    property var captureConfiguration: null
    property var applyConfiguration: null
    property var applyConfigurationDetailed: null
    property var productionStore: null
    property var scriptManager: null
    // 第 162 轮：签名 OCR 语言包安装入口（由 MainContent 按权限注入）。
    property var ocrPackManager: null
    property bool ocrPackCanInstall: false
    property bool ocrPackCanConfigure: false
    property string ocrPackPostInstallMessage: ""
    property string ocrPackPostInstallTone: "neutral"
    // 可选：{ 插件ID: 版本字符串 | { version, status, available } | bool }
    // 传入后部署检查会同时核验插件加载状态与版本。
    property var installedPlugins: ({})
    property var deploymentRequirements: []
    property string selectedRecipeId: ""
    property string statusText: "选择一个产品配方，或用当前状态新建配方"
    property var currentRecipe: null
    property var lastApplyReport: ({})
    property var productionTemplates: [
        {
            templateId: "default.workstation",
            templateVersion: 1,
            name: "default.workstation",
            checksum: "",
            builtIn: true
        }
    ]
    property string selectedProductionTemplateId: "default.workstation"
    property int selectedProductionTemplateVersion: 1
    property var productionTemplateRequestId: 0
    property string productionTemplateMessage: ""
    // 最近一次"对比当前配置"的结果
    property var diffRows: []
    property var preflightResult: ({})
    property var releaseRows: []
    property int selectedReleaseVersion: 0
    property var deploymentReport: ({})
    property var importInspection: ({})
    property string pendingImportPath: ""
    property var pendingRuntimeConfirmationIds: []
    // ---- 部署包现场绑定配置档与导入预览（第 161 轮）----
    // 后端不可用时全部回退到旧的 inspect/import 流程。
    property var bindingProfiles: []
    property string selectedBindingProfileId: ""
    property string selectedBindingProfileLabel: ""
    // 手工覆盖：{connectionName: {field: 原始类型值}}；删除键表示未提供
    property var manualBindingOverrides: ({})
    // 凭据等 secret 输入只保存在内存里，绝不进入状态文本或摘要
    property var secretBindingInputs: ({})
    property var bindingPreviewResult: ({})
    property var bindingPreviewRows: []
    property var bindingPreviewByKey: ({})
    property string bindingPackageChecksum: ""
    property string bindingProfileRevision: ""
    property string bindingProfileLoadError: ""
    property string bindingPreviewError: ""
    property bool bindingPreviewErrorIsError: true
    property string pendingRestorePath: ""
    property int pendingRollbackVersion: 0
    readonly property bool canEdit: AuthManager.authenticated
                                    && AuthManager.can("recipe.edit")
    readonly property bool canPublish: AuthManager.authenticated
                                       && AuthManager.can("recipe.publish")
    readonly property bool compactHeader: width < 960
    readonly property bool stackDetailCards: width < 940
    readonly property string statusTone: {
        var text = String(statusText)
        if (text.indexOf("失败") >= 0 || text.indexOf("无权") >= 0
                || text.indexOf("不可用") >= 0 || text.indexOf("无效") >= 0
                || text.indexOf("不能") >= 0 || text.indexOf("请先") >= 0
                || text.indexOf("为空") >= 0 || text.indexOf("已存在") >= 0
                || text.indexOf("未通过") >= 0)
            return "danger"
        if (text.indexOf("已") >= 0 || text.indexOf("成功") >= 0)
            return "success"
        return "neutral"
    }
    readonly property var currentConfiguration: currentRecipe
                                                 ? (currentRecipe.configuration || {}) : ({})
    readonly property int cameraCount: (currentConfiguration.cameras || []).length
    readonly property int connectionCount: (currentConfiguration.connections || []).length
    readonly property int algorithmCount: (currentConfiguration.algorithms || []).length
    readonly property int variableCount: (currentConfiguration.variables || []).length
    readonly property int stateCount: currentConfiguration.stateMachine
                                      ? (currentConfiguration.stateMachine.states || []).length : 0
    readonly property int windowScriptCount: currentConfiguration.scripts
                                             ? (currentConfiguration.scripts.windows || []).length : 0
    readonly property int deploymentRequirementCount: deploymentRequirements.length
    readonly property var selectedProductionRecordConfig: ({
        templateId: String(selectedProductionTemplateId || "default.workstation"),
        templateVersion: Math.max(1, Number(selectedProductionTemplateVersion || 1))
    })
    readonly property var productionTemplateOptions:
        root.buildProductionTemplateOptions()
    readonly property int selectedProductionTemplateIndex:
        root.findProductionTemplateIndex(selectedProductionTemplateId,
                                         selectedProductionTemplateVersion)
    readonly property var selectedProductionTemplateOption: {
        var options = root.productionTemplateOptions
        var index = root.selectedProductionTemplateIndex
        return index >= 0 && index < options.length ? options[index] : ({})
    }
    readonly property string productionTemplateSummary: {
        var option = root.selectedProductionTemplateOption || ({})
        var parts = [
            String(option.templateId || root.selectedProductionTemplateId) + " v"
            + Number(option.templateVersion || root.selectedProductionTemplateVersion)
        ]
        if (option.checksum)
            parts.push(String(option.checksum).substring(0, 12))
        if (option.builtIn === true)
            parts.push(Language.text("内置"))
        if (root.productionTemplateMessage !== "")
            parts.push(root.productionTemplateMessage)
        return parts.join(" · ")
    }
    readonly property string productionTemplateTone:
        root.productionTemplateMessage.indexOf("失败") >= 0
        || root.productionTemplateMessage.indexOf("未连接") >= 0
        || root.productionTemplateMessage.indexOf("未启动") >= 0
        ? "warning" : "neutral"
    readonly property var lastApplyValidation: lastApplyReport
                                               && lastApplyReport.validation
                                               ? lastApplyReport.validation : ({})
    readonly property var lastApplyBlockers: lastApplyValidation.blockers
                                             || []
    readonly property var lastApplyWarnings: lastApplyValidation.warnings
                                             || []
    readonly property int publishedVersion: currentRecipe
                                            ? Number(currentRecipe.publishedVersion
                                                     || currentRecipe.version || 0) : 0
    readonly property bool hasUnpublishedChanges: currentRecipe
                                                  && currentRecipe.hasUnpublishedChanges === true
    readonly property string releaseStateText: currentRecipe === null
            ? Language.text("未选择配方")
            : publishedVersion <= 0 ? Language.text("尚未发布")
            : hasUnpublishedChanges ? Language.text("有未发布更改")
            : Language.text("已发布")
    readonly property string releaseStateTone: publishedVersion <= 0 ? "warning"
            : hasUnpublishedChanges ? "warning" : "success"
    readonly property var preflightBlockers: preflightResult
                                            && preflightResult.blockers
                                            ? preflightResult.blockers : []
    readonly property var preflightWarnings: preflightResult
                                            && preflightResult.warnings
                                            ? preflightResult.warnings : []
    readonly property string preflightStateText: {
        if (!preflightResult || Object.keys(preflightResult).length === 0)
            return Language.text("尚未检查")
        if (preflightResult.ok !== true)
            return Language.text("发布前检查未通过")
        return preflightWarnings.length > 0
                ? Language.text("检查通过，有待确认项")
                : Language.text("发布前检查通过")
    }
    readonly property string preflightStateTone: {
        if (!preflightResult || Object.keys(preflightResult).length === 0)
            return "neutral"
        if (preflightResult.ok !== true)
            return "danger"
        return preflightWarnings.length > 0 ? "warning" : "success"
    }
    readonly property int selectedReleaseIndex: {
        for (var i = 0; i < releaseRows.length; ++i) {
            if (Number(releaseRows[i].version) === Number(selectedReleaseVersion))
                return i
        }
        return -1
    }
    readonly property var releaseOptions: {
        var result = []
        for (var i = 0; i < releaseRows.length; ++i) {
            var release = releaseRows[i]
            result.push({
                version: Number(release.version),
                label: "v" + Number(release.version)
                       + (Number(release.version) === publishedVersion
                          ? " · " + Language.text("当前发布") : "")
            })
        }
        return result
    }
    readonly property color releaseStateColor: releaseStateTone === "success"
            ? Theme.success : releaseStateTone === "danger" ? Theme.danger
            : Theme.warning
    // 部署包检查本身的问题（不含绑定问题）。
    readonly property var importBlockers: importInspection
                                          && importInspection.blockers
                                          ? importInspection.blockers : []
    readonly property var importWarnings: importInspection
                                          && importInspection.warnings
                                          ? importInspection.warnings : []
    // 预览返回的全部问题（检查 + 绑定），展示在同一个问题区。
    // 预览的 blockers/warnings 已经包含部署包检查的结果，不能再叠加一次。
    readonly property var deploymentIssueBlockers:
        root.bindingPreviewSupported
        ? root.bindingPreviewBlockers : root.importBlockers
    readonly property var deploymentIssueWarnings:
        root.bindingPreviewSupported
        ? root.bindingPreviewWarnings : root.importWarnings
    readonly property var importRuntimeRequirements: {
        var inspection = importInspection || ({})
        if (inspection.runtimeRequirements)
            return inspection.runtimeRequirements
        return []
    }
    readonly property var ocrRuntimeRequirementsNeedingAction: {
        var result = []
        var requirements = root.importRuntimeRequirements || []
        for (var i = 0; i < requirements.length; ++i) {
            var requirement = requirements[i] || ({})
            if (String(requirement.kind || "") === "ocrLanguage"
                    && String(requirement.status || "") !== "passed")
                result.push(requirement)
        }
        return result
    }
    readonly property bool hasOcrRuntimeRequirementAction:
        root.ocrRuntimeRequirementsNeedingAction.length > 0
    // 新接口可用时才走"配置档 + 预览"流程；旧 fake manager 仍走旧流程。
    readonly property bool bindingPreviewSupported: recipeMgr !== null
            && typeof recipeMgr.previewDeploymentBindings === "function"
            && typeof recipeMgr.importDeploymentWithProfile === "function"
    readonly property bool bindingProfileApiSupported: recipeMgr !== null
            && typeof recipeMgr.listSiteBindingProfiles === "function"
    // 连接管理器：默认取配方管理器持有的那个；也允许外部显式传入。
    property var connectionMgr: null
    readonly property var bindingConnectionMgr: {
        if (root.connectionMgr)
            return root.connectionMgr
        if (!recipeMgr)
            return null
        try {
            return recipeMgr.connectionManager || null
        } catch (error) {
            return null
        }
    }
    readonly property var bindingProfileOptions: {
        var result = [{
            id: "",
            label: Language.text("手动填写")
        }]
        var list = root.bindingProfiles || []
        for (var i = 0; i < list.length; ++i) {
            var item = list[i] || ({})
            var id = String(item.id || "")
            if (id === "")
                continue
            result.push({
                id: id,
                label: String(item.label || id),
                revision: String(item.revision || ""),
                bindingCount: Number(item.bindingCount || 0)
            })
        }
        return result
    }
    readonly property int selectedBindingProfileIndex: {
        for (var i = 0; i < root.bindingProfileOptions.length; ++i) {
            if (String(root.bindingProfileOptions[i].id || "")
                    === String(root.selectedBindingProfileId || ""))
                return i
        }
        return 0
    }
    readonly property var bindingPreviewBlockers:
            root.bindingPreviewResult && root.bindingPreviewResult.blockers
            ? root.bindingPreviewResult.blockers : []
    readonly property var bindingPreviewWarnings:
            root.bindingPreviewResult && root.bindingPreviewResult.warnings
            ? root.bindingPreviewResult.warnings : []
    readonly property int bindingPreviewRowCount: root.bindingPreviewRows.length
    readonly property int bindingPreviewMatchedCount:
            root.bindingPreviewResult && root.bindingPreviewResult.matchedCount !== undefined
            ? Number(root.bindingPreviewResult.matchedCount || 0) : 0
    readonly property int bindingPreviewManualCount:
            root.bindingPreviewResult && root.bindingPreviewResult.manualCount !== undefined
            ? Number(root.bindingPreviewResult.manualCount || 0) : 0
    readonly property string deploymentReportText: {
        if (!deploymentReport || Object.keys(deploymentReport).length === 0)
            return ""
        if (deploymentReport.ok !== true)
            return String(deploymentReport.error || Language.text("部署包导出失败"))
        return Language.text("已导出") + " v" + Number(deploymentReport.version || 0)
                + " · " + Language.text("附件") + " "
                + Number(deploymentReport.assetCount || 0)
                + " · " + Language.text("站点绑定") + " "
                + Number(deploymentReport.siteRequirementCount || 0)
                + " · " + Language.text("凭据") + " "
                + Number(deploymentReport.credentialRequirementCount || 0)
                + (Number(deploymentReport.runtimeRequirementCount || 0) > 0
                   ? " · " + Language.text("运行依赖") + " "
                     + Number(deploymentReport.runtimeRequirementCount || 0)
                   : "")
    }
    readonly property string importSummaryText: {
        if (!importInspection || Object.keys(importInspection).length === 0)
            return ""
        var name = String(importInspection.name || "")
        var version = Number(importInspection.version || 0)
        var parts = []
        parts.push((name !== "" ? name + " · " : "") + "v" + version)
        parts.push(Language.text("附件") + " "
                   + Number(importInspection.assetCount || 0))
        if (root.bindingPreviewSupported) {
            parts.push(String(root.bindingPreviewRowCount) + " "
                       + Language.text("绑定行"))
            parts.push(Language.text("匹配数") + " "
                       + String(root.bindingPreviewMatchedCount))
            parts.push(Language.text("手工数") + " "
                       + String(root.bindingPreviewManualCount))
        } else {
            parts.push(Language.text("需绑定字段") + " "
                       + importBindingModel.count)
        }
        return parts.join(" · ")
    }
    readonly property bool importAllowed: {
        if (root.bindingPreviewSupported) {
            // 新流程：ready 为真、两边都无阻塞、且拿到了预览令牌。
            return root.bindingPreviewResult.ready === true
                    && root.deploymentIssueBlockers.length === 0
                    && root.bindingPackageChecksum !== ""
        }
        return importInspection && importInspection.ok === true
                && importBlockers.length === 0
    }

    ListModel { id: recipeModel }
    ListModel { id: importBindingModel }
    ListModel {
        id: bindingPreviewModel
        objectName: "recipeDeploymentBindingPreviewModel"
    }

    // 绑定输入的防抖刷新：预览每次成功都会写一条访问审计，
    // 不能每敲一个字就调用一次。
    Timer {
        id: bindingPreviewTimer
        interval: 300
        repeat: false
        onTriggered: root.refreshBindingPreview()
    }

    component ActionButton: FluentActionButton {
    }

    component DetailField: FluentTextField {
        property int fieldWidth: Theme.fieldWideWidth
        Layout.fillWidth: false
        Layout.preferredWidth: fieldWidth
        Layout.preferredHeight: 36
        font.pixelSize: Theme.fontBodyLarge
    }

    // 绑定行编辑器：由描述符类型驱动控件，保留原始值类型。
    // secret 行只显示"是否已填写"，绝不回显后端值。
    component BindingPreviewEditor: Item {
        id: previewEditor

        property string rowType: "string"
        property var descriptor: ({})
        property bool secret: false
        property bool opaque: false
        property var value: ""
        property bool localEditActive: false
        signal valueEdited(var newValue)

        readonly property var selectOptions:
            root.bindingRowSelectOptions(previewEditor.descriptor)
        // 数值校验器按描述符的 integer / min / max 生成：
        // 整数走 IntValidator，其余走 DoubleValidator。
        // 数值校验器按描述符的 integer / min / max 生成：
        // 整数用 IntValidator，其余用 DoubleValidator。
        readonly property real fieldMinimum:
            previewEditor.descriptor
            && previewEditor.descriptor.min !== undefined
            ? Number(previewEditor.descriptor.min) : -1e12
        readonly property real fieldMaximum:
            previewEditor.descriptor
            && previewEditor.descriptor.max !== undefined
            ? Number(previewEditor.descriptor.max) : 1e12

        function syncInputsFromValue() {
            const next = previewEditor.value === undefined
                    || previewEditor.value === null
                    ? "" : String(previewEditor.value)
            if (!stringInput.activeFocus)
                stringInput.text = next
            if (!numberInput.activeFocus)
                numberInput.text = next
            if (!stringInput.activeFocus && !numberInput.activeFocus)
                previewEditor.localEditActive = false
        }

        onValueChanged: previewEditor.syncInputsFromValue()
        Component.onCompleted: previewEditor.syncInputsFromValue()

        FluentTextField {
            id: stringInput
            objectName: "recipeDeploymentBindingTextInput"
            anchors.fill: parent
            visible: !previewEditor.opaque
                     && (previewEditor.rowType === "string"
                         || previewEditor.rowType === "password"
                         || previewEditor.rowType === "serialPort")
            compact: true
            echoMode: previewEditor.secret ? TextInput.Password : TextInput.Normal
            text: ""
            placeholderText: previewEditor.secret
                             ? Language.text("仅本次导入使用")
                             : Language.text("目标工位值")
            onTextEdited: {
                previewEditor.localEditActive = true
                previewEditor.valueEdited(text)
            }
            onEditingFinished: previewEditor.localEditActive = false
        }

        FluentTextField {
            id: numberInput
            objectName: "recipeDeploymentBindingNumberInput"
            anchors.fill: parent
            visible: !previewEditor.opaque
                     && previewEditor.rowType === "number"
            compact: true
            text: ""
            validator: previewEditor.descriptor
                       && previewEditor.descriptor.integer === true
                       ? integerValidator : doubleValidator
            IntValidator {
                id: integerValidator
                bottom: Math.floor(previewEditor.fieldMinimum)
                top: Math.ceil(previewEditor.fieldMaximum)
            }
            DoubleValidator {
                id: doubleValidator
                bottom: previewEditor.fieldMinimum
                top: previewEditor.fieldMaximum
                decimals: 6
            }
            onTextEdited: {
                previewEditor.localEditActive = true
                var source = String(text).trim()
                if (source === "") {
                    previewEditor.valueEdited("")
                    return
                }
                var number = Number(source)
                // 保留 number 类型；0 是有效值。
                previewEditor.valueEdited(isFinite(number) ? number : source)
            }
            onEditingFinished: {
                previewEditor.localEditActive = false
                var source = String(text).trim()
                if (source !== "" && isFinite(Number(source)))
                    text = String(Number(source))
            }
        }

        FluentSwitch {
            id: booleanInput
            objectName: "recipeDeploymentBindingBooleanInput"
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            visible: !previewEditor.opaque
                     && previewEditor.rowType === "boolean"
            text: previewEditor.value === true ? Language.text("开启")
                                               : Language.text("关闭")
            checked: previewEditor.value === true
            onToggled: previewEditor.valueEdited(checked)
        }

        FluentComboBox {
            id: selectInput
            objectName: "recipeDeploymentBindingSelectInput"
            anchors.fill: parent
            visible: !previewEditor.opaque
                     && previewEditor.rowType === "select"
            compact: true
            model: previewEditor.selectOptions.labels
            currentIndex: root.bindingRowSelectIndex(previewEditor.descriptor,
                                                    previewEditor.value)
            onActivated: function(index) {
                var options = previewEditor.selectOptions
                if (index < 0 || index >= options.values.length)
                    return
                // 保留选项的原始值类型
                previewEditor.valueEdited(options.values[index])
            }
        }

        Label {
            anchors.fill: parent
            visible: previewEditor.opaque
            text: Language.text("不参与应用")
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMicro
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: Text.AlignHCenter
        }
    }

    // 摘要区单行指标：名称在左、数值在右，六项纵向排列成规格表
    component MetricRow: Item {
        id: metric

        property string title: ""
        property string value: "0"

        Layout.fillWidth: true
        Layout.preferredHeight: 34

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 8
            anchors.rightMargin: 8
            spacing: 8

            Label {
                Layout.fillWidth: true
                text: metric.title
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                elide: Text.ElideRight
            }
            Label {
                text: metric.value
                color: Theme.textPrimary
                font.pixelSize: Theme.fontBody
                font.weight: Font.DemiBold
                font.family: Theme.fontFamilyMono
            }
        }
    }

    function shortTimestamp(value) {
        var text = String(value || "")
        if (text.length >= 16)
            return text.substring(0, 10) + " " + text.substring(11, 16)
        return text
    }

    function baseName(path) {
        var text = String(path || "")
        var slash = Math.max(text.lastIndexOf("/"), text.lastIndexOf("\\"))
        return slash >= 0 ? text.substring(slash + 1) : text
    }

    function defaultProductionTemplate() {
        return {
            templateId: "default.workstation",
            templateVersion: 1,
            name: "default.workstation",
            checksum: "",
            builtIn: true
        }
    }

    function productionTemplateKey(templateId, templateVersion) {
        return String(templateId || "").trim() + "@"
                + Math.max(1, Number(templateVersion || 1))
    }

    function normalizedProductionTemplates(rows) {
        var result = []
        var seen = {}
        var list = rows || []
        for (var i = 0; i < list.length; ++i) {
            var row = list[i] || {}
            var id = String(row.templateId !== undefined
                            ? row.templateId : (row.template_id || "")).trim()
            var version = Number(row.templateVersion !== undefined
                                 ? row.templateVersion : row.version)
            if (id === "" || !isFinite(version) || version <= 0)
                continue
            var key = root.productionTemplateKey(id, version)
            if (seen[key])
                continue
            seen[key] = true
            result.push({
                templateId: id,
                templateVersion: version,
                name: String(row.name || ""),
                checksum: String(row.checksum || ""),
                builtIn: row.builtIn === true || row.built_in === true
            })
        }
        var defaultKey = root.productionTemplateKey("default.workstation", 1)
        if (!seen[defaultKey])
            result.unshift(root.defaultProductionTemplate())
        return result
    }

    function buildProductionTemplateOptions() {
        var source = root.productionTemplates || []
        var result = []
        var seen = {}
        for (var i = 0; i < source.length; ++i) {
            var item = source[i] || {}
            var id = String(item.templateId || "").trim()
            var version = Number(item.templateVersion || 0)
            if (id === "" || version <= 0)
                continue
            var key = root.productionTemplateKey(id, version)
            if (seen[key])
                continue
            seen[key] = true
            var name = String(item.name || "").trim()
            var label = id + " · v" + version
                    + (name !== "" && name !== id ? " · " + name : "")
                    + (item.builtIn === true ? " · " + Language.text("内置") : "")
            result.push({
                key: key,
                templateId: id,
                templateVersion: version,
                name: name,
                checksum: String(item.checksum || ""),
                builtIn: item.builtIn === true,
                label: label
            })
        }
        var selectedKey = root.productionTemplateKey(
                    root.selectedProductionTemplateId,
                    root.selectedProductionTemplateVersion)
        if (!seen[selectedKey]) {
            var selectedId =
                    String(root.selectedProductionTemplateId || "default.workstation")
            var selectedVersion =
                    Math.max(1, Number(root.selectedProductionTemplateVersion || 1))
            result.push({
                key: selectedKey,
                templateId: selectedId,
                templateVersion: selectedVersion,
                name: "",
                checksum: "",
                builtIn: false,
                label: selectedId + " · v" + selectedVersion
                       + " · " + Language.text("当前配方")
            })
        }
        return result
    }

    function findProductionTemplateIndex(templateId, templateVersion) {
        var target = root.productionTemplateKey(templateId, templateVersion)
        var options = root.productionTemplateOptions
        for (var i = 0; i < options.length; ++i) {
            if (String(options[i].key || "") === target)
                return i
        }
        return 0
    }

    function syncProductionRecordFromRecipe(recipe) {
        var record = ApplicationConfig.productionRecordFromConfiguration(
                    recipe ? recipe.configuration : null)
        selectedProductionTemplateId = String(record.templateId)
        selectedProductionTemplateVersion = Number(record.templateVersion)
    }

    function withSelectedProductionRecord(configuration) {
        return ApplicationConfig.configurationWithProductionRecord(
                    configuration, root.selectedProductionRecordConfig)
    }

    function syncDeploymentRequirementsFromRecipe(recipe) {
        deploymentRequirements =
                ApplicationConfig.deploymentRequirementsFromConfiguration(
                    recipe ? recipe.configuration : null)
    }

    function withSelectedDeploymentRequirements(configuration) {
        return ApplicationConfig.configurationWithDeploymentRequirements(
                    configuration, root.deploymentRequirements)
    }

    function applyDeploymentRequirements(requirements) {
        const validation =
                ApplicationConfig.deploymentRequirementsValidation(requirements)
        if (validation.ok !== true) {
            const issue = validation.issues.length > 0
                    ? validation.issues[0] : ({})
            statusText = String(issue.message
                                || Language.text("运行依赖定义无效"))
            return false
        }
        deploymentRequirements =
                ApplicationConfig.cloneDeploymentRequirements(requirements)
        deploymentRequirementsDialog.close()
        statusText = Language.text("运行依赖草稿已更新，保存配方后生效")
        return true
    }

    function openDeploymentRequirementsEditor() {
        if (!root.canEdit) {
            statusText = Language.text("当前用户无权编辑配方")
            return false
        }
        deploymentRequirementsDialog.openWith(root.deploymentRequirements)
        return true
    }

    function refreshProductionTemplates() {
        productionTemplateMessage = ""
        if (!productionStore
                || typeof productionStore.queryData !== "function") {
            productionTemplates = root.normalizedProductionTemplates([])
            productionTemplateMessage =
                    Language.text("生产账本未连接，沿用内置 default.workstation v1")
            return
        }
        var requestId = Number(productionStore.queryData(
                                   "recordTemplates",
                                   {page: 1, pageSize: 200}) || 0)
        productionTemplateRequestId = requestId
        if (requestId <= 0) {
            productionTemplates = root.normalizedProductionTemplates([])
            productionTemplateMessage =
                    Language.text("记录模板查询未启动，沿用内置 default.workstation v1")
        }
    }

    function handleProductionTemplateQuery(requestId, ok, result, error) {
        if (Number(requestId) !== Number(root.productionTemplateRequestId)
                || root.productionTemplateRequestId === 0)
            return
        root.productionTemplateRequestId = 0
        if (!ok) {
            root.productionTemplates =
                    root.normalizedProductionTemplates([])
            root.productionTemplateMessage =
                    Language.text("记录模板读取失败：") + String(error || "")
            return
        }
        var rows = result && result.rows ? result.rows : []
        root.productionTemplates = root.normalizedProductionTemplates(rows)
        root.productionTemplateMessage =
                Language.text("已载入") + " " + rows.length + " "
                + Language.text("个记录模板")
    }

    function applyStageLabel(stage) {
        var labels = {
            "validation": Language.text("应用前检查"),
            "snapshot": Language.text("回滚快照"),
            "stop": Language.text("停止运行"),
            "variables": Language.text("全局变量"),
            "connections": Language.text("设备连接"),
            "cameras": Language.text("相机"),
            "calibration": Language.text("标定"),
            "algorithms": Language.text("算法"),
            "scripts": Language.text("脚本"),
            "motion": Language.text("运动配置"),
            "stateMachine": Language.text("状态机"),
            "apply": Language.text("配置应用"),
            "complete": Language.text("完成")
        }
        return labels[String(stage || "")] || String(stage || Language.text("应用"))
    }

    function applyReportStatus(report) {
        var info = report || ({})
        if (info.ok === true)
            return Language.text("配方已应用：") + String(
                        root.currentRecipe ? root.currentRecipe.name || "" : "")
        var error = String(info.error || Language.text("配方恢复失败"))
        if (info.stage === "validation")
            return Language.text("配方应用前检查未通过：") + error
        var message = Language.text("配方应用失败（")
                + root.applyStageLabel(info.stage)
                + (Language.english ? "): " : "）：") + error
        if (info.rolledBack === true)
            return message + (Language.english ? "; rolled back" : "，已自动回滚")
        if (String(info.rollbackError || "") !== "")
            return message + (Language.english ? "; rollback failed: "
                                               : "；自动回滚失败：")
                    + String(info.rollbackError)
        return message
    }

    function clearReleaseState() {
        preflightResult = ({})
        releaseRows = []
        selectedReleaseVersion = 0
        deploymentReport = ({})
        importInspection = ({})
        pendingImportPath = ""
        pendingRuntimeConfirmationIds = []
        pendingRestorePath = ""
        pendingRollbackVersion = 0
        importBindingModel.clear()
        selectedBindingProfileId = ""
        selectedBindingProfileLabel = ""
        bindingProfiles = []
        root.resetBindingPreviewState()
    }

    function selectReleaseVersion(version) {
        var target = Number(version)
        for (var i = 0; i < releaseRows.length; ++i) {
            if (Number(releaseRows[i].version) === target) {
                selectedReleaseVersion = target
                return
            }
        }
        selectedReleaseVersion = releaseRows.length > 0
                ? Number(releaseRows[0].version) : 0
    }

    function refreshVersionState() {
        preflightResult = ({})
        releaseRows = []
        if (!recipeMgr || selectedRecipeId === "") {
            selectedReleaseVersion = 0
            return
        }
        if (typeof recipeMgr.recipeReleases === "function")
            releaseRows = recipeMgr.recipeReleases(selectedRecipeId) || []
        if (typeof recipeMgr.preflightRecipe === "function")
            preflightResult = recipeMgr.preflightRecipe(selectedRecipeId) || ({})
        var preferred = Number(selectedReleaseVersion)
        if (preferred <= 0 || preferred !== publishedVersion)
            preferred = publishedVersion
        var found = false
        for (var i = 0; i < releaseRows.length; ++i) {
            if (Number(releaseRows[i].version) === preferred) {
                found = true
                break
            }
        }
        if (!found && releaseRows.length > 0)
            preferred = Number(releaseRows[0].version)
        selectedReleaseVersion = found || releaseRows.length > 0 ? preferred : 0
    }

    function reloadRecipes() {
        recipeModel.clear()
        if (!recipeMgr)
            return
        var recipes = recipeMgr.recipes
        for (var i = 0; i < recipes.length; ++i) {
            var recipe = recipes[i]
            recipeModel.append({
                recipeId: recipe.id,
                recipeName: recipe.name,
                productCode: recipe.productCode || "",
                updatedAt: recipe.updatedAt || "",
                status: recipe.status || "draft",
                version: Number(recipe.version || 0)
            })
        }
    }

    function selectRecipe(recipeId) {
        if (!recipeMgr)
            return
        var recipe = root.canEdit ? recipeMgr.loadRecipe(recipeId)
                                  : recipeMgr.loadRecipeForRun(recipeId)
        if (!recipe || !recipe.configuration) {
            statusText = recipeMgr.lastError || "配方内容无效"
            return
        }
        selectedRecipeId = recipeId
        currentRecipe = recipe
        recipeNameField.text = recipe.name || ""
        productCodeField.text = recipe.productCode || ""
        descriptionField.text = recipe.description || ""
        syncProductionRecordFromRecipe(recipe)
        syncDeploymentRequirementsFromRecipe(recipe)
        lastApplyReport = ({})
        deploymentReport = ({})
        importInspection = ({})
        refreshVersionState()
        statusText = "已读取配方，应用后才会切换设备配置"
    }

    function newRecipe() {
        if (!AuthManager.can("recipe.edit")) {
            statusText = "当前用户无权新建配方"
            return
        }
        selectedRecipeId = ""
        currentRecipe = null
        recipeNameField.text = ""
        productCodeField.text = ""
        descriptionField.text = ""
        lastApplyReport = ({})
        selectedProductionTemplateId = "default.workstation"
        selectedProductionTemplateVersion = 1
        deploymentRequirements = []
        clearReleaseState()
        statusText = "输入名称后，可将当前整机状态保存为新配方"
    }

    function saveFromCurrentState() {
        if (!AuthManager.can("recipe.edit")) {
            statusText = "当前用户无权编辑配方"
            return
        }
        if (!recipeMgr) {
            statusText = "配方管理器不可用"
            return
        }
        if (!captureConfiguration) {
            statusText = "当前配置快照接口不可用"
            return
        }
        var configuration = captureConfiguration()
        if (!configuration || Object.keys(configuration).length === 0) {
            statusText = "当前配置为空，无法保存配方"
            return
        }
        configuration = root.withSelectedProductionRecord(configuration)
        configuration = root.withSelectedDeploymentRequirements(configuration)
        var id = recipeMgr.saveRecipe(selectedRecipeId,
                                      recipeNameField.text,
                                      productCodeField.text,
                                      descriptionField.text,
                                      configuration)
        if (id === "") {
            statusText = recipeMgr.lastError
            return
        }
        selectedRecipeId = id
        recipeSaved()
        statusText = "整机配方已保存"
        reloadRecipes()
        selectRecipe(id)
    }

    function applySelectedRecipe() {
        if (executionActive) {
            statusText = Language.text("运行中不能切换配方，请先停止")
            return
        }
        if (!currentRecipe || !currentRecipe.configuration) {
            statusText = "请先选择配方"
            return
        }
        if (!applyConfiguration && !applyConfigurationDetailed) {
            statusText = "整机配置恢复接口不可用"
            return
        }
        if (!recipeMgr.canApplyRecipe(selectedRecipeId)) {
            statusText = recipeMgr.lastError || "该配方尚未发布，不能投入生产"
            return
        }
        var configuration = root.withSelectedProductionRecord(
                    currentRecipe.configuration)
        if (typeof root.applyConfigurationDetailed === "function") {
            lastApplyReport = root.applyConfigurationDetailed(configuration) || ({})
        } else {
            var applied = applyConfiguration(configuration) === true
            lastApplyReport = {
                ok: applied,
                stage: applied ? "complete" : "apply",
                error: applied ? "" : Language.text("配方恢复失败，请查看日志"),
                rolledBack: false,
                rollbackError: "",
                validation: {blockers: [], warnings: [], checks: []}
            }
        }
        if (lastApplyReport.ok !== true) {
            statusText = root.applyReportStatus(lastApplyReport)
            return
        }
        statusText = root.applyReportStatus(lastApplyReport)
        recipeApplied(currentRecipe.name || "", currentRecipe.productCode || "")
    }

    function exportSelectedRecipe(url) {
        if (!recipeMgr || selectedRecipeId === "")
            return
        var path = ExportUtils.localPath(url)
        if (path === "")
            return
        statusText = recipeMgr.exportRecipe(selectedRecipeId, path)
                ? "配方已导出：" + path
                : (recipeMgr.lastError || "导出失败")
    }

    function importRecipeFile(url) {
        if (!recipeMgr)
            return
        var path = ExportUtils.localPath(url)
        if (path === "")
            return
        var id = recipeMgr.importRecipe(path)
        if (id === "") {
            statusText = recipeMgr.lastError || "导入失败"
            return
        }
        reloadRecipes()
        selectRecipe(id)
        statusText = "配方已导入，状态为草稿，请核对后发布"
    }

    function sectionLabel(key) {
        var labels = {
            "cameras": Language.text("相机"),
            "calibration": Language.text("标定配置"),
            "connections": Language.text("设备连接"),
            "algorithms": Language.text("算法"),
            "variables": Language.text("全局变量"),
            "scripts": Language.text("脚本"),
            "deploymentRequirements": Language.text("运行依赖"),
            "layout": Language.text("运行布局"),
            "motion": Language.text("运动配置"),
            "stateMachine": Language.text("状态机"),
            "execution": Language.text("执行设置"),
            "productionRecord": Language.text("生产记录模板")
        }
        return labels[key] || key
    }

    function statusLabel(status) {
        if (status === "same") return Language.text("相同")
        if (status === "added") return Language.text("新增")
        if (status === "removed") return Language.text("删除")
        return Language.text("修改")
    }

    function statusColor(status) {
        if (status === "same") return Theme.textMuted
        if (status === "added") return Theme.success
        if (status === "removed") return Theme.danger
        return Theme.warning
    }

    function diffSelectedRecipe() {
        if (!currentRecipe || !captureConfiguration || !recipeMgr)
            return
        var current = captureConfiguration()
        if (!current || typeof current !== "object") {
            statusText = "当前配置不可用，无法对比"
            return
        }
        diffRows = recipeMgr.compareConfiguration(current, currentRecipe.configuration || {})
        diffPopup.open()
    }

    function duplicateSelectedRecipe() {
        if (!AuthManager.can("recipe.edit")) {
            statusText = "当前用户无权复制配方"
            return
        }
        if (!recipeMgr || selectedRecipeId === "") {
            statusText = "请先选择配方"
            return
        }
        var name = recipeNameField.text.trim()
        var newId = recipeMgr.duplicateRecipe(selectedRecipeId,
                                              name === "" ? "配方副本" : name + " 副本")
        if (newId === "") {
            statusText = recipeMgr.lastError
            return
        }
        reloadRecipes()
        selectRecipe(newId)
        statusText = "配方副本已创建"
    }

    function deleteSelectedRecipe() {
        if (!AuthManager.can("recipe.edit")) {
            statusText = "当前用户无权删除配方"
            return
        }
        if (!recipeMgr || selectedRecipeId === "") {
            statusText = "请先选择配方"
            return
        }
        if (!recipeMgr.deleteRecipe(selectedRecipeId)) {
            statusText = recipeMgr.lastError
            return
        }
        newRecipe()
        reloadRecipes()
        statusText = "配方已删除"
    }

    function publishSelectedRecipe() {
        if (!AuthManager.can("recipe.publish")) {
            statusText = Language.text("当前用户无权发布配方")
            return
        }
        if (!recipeMgr || selectedRecipeId === "") {
            statusText = "请先选择配方"
            return
        }
        var publishedMessage = ""
        if (typeof recipeMgr.publishRecipeVersion === "function") {
            var result = recipeMgr.publishRecipeVersion(selectedRecipeId) || ({})
            if (result.preflight)
                preflightResult = result.preflight
            if (result.ok !== true) {
                statusText = result.error || recipeMgr.lastError
                        || Language.text("发布前检查未通过")
                return
            }
            publishedMessage = Language.text("配方已发布") + " v"
                    + Number(result.version || 0)
                    + (Language.english ? ": " : "，")
                    + Language.text("操作员现在可以使用")
        } else {
            if (!recipeMgr.publishRecipe(selectedRecipeId)) {
                statusText = recipeMgr.lastError
                return
            }
            publishedMessage = Language.text("配方已发布，操作员现在可以使用")
        }
        reloadRecipes()
        selectRecipe(selectedRecipeId)
        statusText = publishedMessage
    }

    function runPreflight() {
        if (!recipeMgr || selectedRecipeId === "") {
            statusText = "请先选择配方"
            return false
        }
        if (typeof recipeMgr.preflightRecipe !== "function")
            return false
        preflightResult = recipeMgr.preflightRecipe(selectedRecipeId) || ({})
        if (preflightResult.ok === true) {
            statusText = preflightWarnings.length > 0
                    ? Language.text("发布前检查通过，仍有待确认项")
                    : Language.text("发布前检查通过")
        } else {
            var blockers = preflightResult.blockers || []
            statusText = blockers.length > 0
                    ? Language.text("发布前检查未通过：")
                      + String(blockers[0].message || "")
                    : Language.text("发布前检查未通过")
        }
        return preflightResult.ok === true
    }

    function requestRollback(version) {
        if (!root.canPublish || Number(version) <= 0)
            return
        pendingRollbackVersion = Number(version)
        rollbackConfirm.open()
    }

    function confirmRollback() {
        rollbackConfirm.close()
        var version = pendingRollbackVersion
        pendingRollbackVersion = 0
        rollbackSelectedRecipe(version)
    }

    function rollbackSelectedRecipe(version) {
        if (!root.canPublish) {
            statusText = Language.text("当前用户无权回滚配方")
            return false
        }
        if (!recipeMgr || selectedRecipeId === "" || Number(version) <= 0) {
            statusText = Language.text("请先选择要回滚的发布版本")
            return false
        }
        if (typeof recipeMgr.rollbackRecipe !== "function") {
            statusText = Language.text("当前配方管理器不支持版本回滚")
            return false
        }
        var result = recipeMgr.rollbackRecipe(selectedRecipeId, Number(version)) || ({})
        if (result.ok !== true) {
            statusText = result.error || recipeMgr.lastError
                    || Language.text("回滚失败")
            return false
        }
        reloadRecipes()
        selectRecipe(selectedRecipeId)
        statusText = Language.text("已回滚到") + " v" + Number(version)
                + (Language.english ? ", " : "，")
                + Language.text("并生成新版本 v")
                + Number(result.version || 0)
        return true
    }

    function exportDeploymentPackageToPath(path) {
        if (!recipeMgr || selectedRecipeId === "") {
            statusText = "请先选择配方"
            return false
        }
        if (typeof recipeMgr.exportDeploymentPackage !== "function") {
            statusText = Language.text("当前配方管理器不支持部署包")
            return false
        }
        var version = selectedReleaseVersion > 0
                ? selectedReleaseVersion : publishedVersion
        if (version <= 0) {
            statusText = Language.text("请先发布配方，再导出部署包")
            return false
        }
        deploymentReport = recipeMgr.exportDeploymentPackage(
                    selectedRecipeId, version, path) || ({})
        if (deploymentReport.ok !== true) {
            statusText = deploymentReport.error || recipeMgr.lastError
                    || Language.text("部署包导出失败")
            return false
        }
        statusText = Language.text("部署包已导出：") + path
        return true
    }

    function inspectDeploymentPackagePath(path) {
        if (!recipeMgr || path === "")
            return false
        if (typeof recipeMgr.inspectDeploymentPackageDetailed !== "function"
                && typeof recipeMgr.inspectDeploymentPackage !== "function") {
            statusText = Language.text("当前配方管理器不支持部署包")
            return false
        }
        pendingImportPath = path
        pendingRuntimeConfirmationIds = []
        ocrPackPostInstallMessage = ""
        ocrPackPostInstallTone = "neutral"
        // 切换部署包：清空上一次的手工覆盖与凭据临时输入。
        resetBindingPreviewState()
        // 默认必须是"手动填写"，不得隐式套用旧配置档。
        selectedBindingProfileId = ""
        selectedBindingProfileLabel = ""
        loadBindingProfiles()
        const inspected = refreshDeploymentInspection(false)
        if (supportsBindingPreview())
            refreshBindingPreview()
        return inspected
    }

    // 把导入弹窗的滚动区滚到底（供测试与预览夹具检查最后一项可达）。
    function scrollDeploymentImportToBottom() {
        const flickable = importPopupScroll.contentItem
        if (!flickable)
            return false
        // ScrollView 的 contentItem 就是 Flickable；contentHeight 才是内容高度。
        if (flickable.contentHeight === undefined)
            return false
        // contentY 会被 Flickable 夹在 [0, contentHeight - height] 内；
        // 直接写 contentHeight 让它自己夹一次即可滚到底。
        flickable.contentY = flickable.contentHeight
        return true
    }

    // 打开部署包导入弹窗（供测试与预览夹具调用）。
    function openDeploymentImportPopup() {
        if (pendingImportPath === "")
            return false
        deploymentImportPopup.open()
        return true
    }

    // 打开现场绑定配置档工作台（供测试与预览夹具调用）。
    function openBindingProfileManager() {
        deploymentBindingProfileDialog.openManagerWithPreferred(
                    String(root.selectedBindingProfileId || ""))
        return true
    }

    function openOcrPackManager() {
        if (!root.ocrPackManager) {
            root.ocrPackPostInstallMessage = Language.text("语言包管理器未就绪")
            root.ocrPackPostInstallTone = "danger"
            return false
        }
        root.ocrPackPostInstallMessage = ""
        root.ocrPackPostInstallTone = "neutral"
        return ocrLanguagePackDialog.openManager()
    }

    function runtimeOcrRequirementFailures() {
        var failures = []
        var requirements = root.importRuntimeRequirements || []
        for (var i = 0; i < requirements.length; ++i) {
            var requirement = requirements[i] || ({})
            if (String(requirement.kind || "") === "ocrLanguage"
                    && String(requirement.status || "") !== "passed")
                failures.push(requirement)
        }
        return failures
    }

    function refreshAfterOcrPackInstall(activeRevision) {
        var path = String(root.pendingImportPath || "")
        if (path === "" || !root.recipeMgr) {
            root.ocrPackPostInstallMessage = Language.text("语言包安装成功")
            root.ocrPackPostInstallTone = "success"
            root.statusText = root.ocrPackPostInstallMessage
            return false
        }

        const beforeInspection = root.importInspection || ({})
        const previousBindingChecksum = String(root.bindingPackageChecksum || "")
        const previousInspectionChecksum =
                String(beforeInspection.checksum || "")
        const previousPackageId =
                String(beforeInspection.packageId || "")
        const previousVersion = Number(beforeInspection.version || 0)

        // 保留配置档选择、手工覆盖、凭据草稿与人工确认，仅重新核验。
        root.refreshDeploymentInspection(true)
        var previewOk = true
        if (root.supportsBindingPreview())
            previewOk = root.refreshBindingPreview()

        const afterInspection = root.importInspection || ({})
        var identityChanged = false
        if (root.supportsBindingPreview()) {
            const nextChecksum = String(root.bindingPackageChecksum || "")
            if (previousBindingChecksum !== "" && nextChecksum !== ""
                    && previousBindingChecksum !== nextChecksum)
                identityChanged = true
            if (!previewOk && previousBindingChecksum !== ""
                    && nextChecksum === "")
                identityChanged = true
        }
        const nextInspectionChecksum =
                String(afterInspection.checksum || "")
        if (previousInspectionChecksum !== ""
                && nextInspectionChecksum !== ""
                && previousInspectionChecksum !== nextInspectionChecksum)
            identityChanged = true
        const nextPackageId = String(afterInspection.packageId || "")
        if (previousPackageId !== "" && nextPackageId !== ""
                && previousPackageId !== nextPackageId)
            identityChanged = true
        const nextVersion = Number(afterInspection.version || 0)
        if (previousVersion > 0 && nextVersion > 0
                && previousVersion !== nextVersion)
            identityChanged = true

        if (identityChanged) {
            root.inspectDeploymentPackagePath(path)
            root.ocrPackPostInstallMessage = Language.text(
                        "部署包在语言包安装期间已变化，已重新检查并清空现场输入")
            root.ocrPackPostInstallTone = "danger"
            root.statusText = root.ocrPackPostInstallMessage
            return false
        }

        const remainingOcrFailures = root.runtimeOcrRequirementFailures()
        if (remainingOcrFailures.length > 0) {
            root.ocrPackPostInstallMessage = Language.text(
                        "语言包安装成功，但 OCR 运行依赖仍未通过，部署仍被阻断")
            root.ocrPackPostInstallTone = "danger"
            root.statusText = root.ocrPackPostInstallMessage
            return false
        }
        if (afterInspection.ok !== true) {
            root.ocrPackPostInstallMessage = Language.text(
                        "语言包安装成功，OCR 依赖已满足，但部署复检仍有其他阻塞项")
            root.ocrPackPostInstallTone = "danger"
            root.statusText = root.ocrPackPostInstallMessage
            return false
        }
        root.ocrPackPostInstallMessage = Language.text(
                    "语言包安装成功，部署复检通过")
        root.ocrPackPostInstallTone = "success"
        root.statusText = root.ocrPackPostInstallMessage
        return true
    }

    function runtimeEnvironmentSnapshot() {
        if (root.scriptManager
                && typeof root.scriptManager.visionEnvironment === "function") {
            return root.scriptManager.visionEnvironment() || ({})
        }
        return ({})
    }

    function refreshDeploymentInspection(preserveBindings) {
        if (!recipeMgr || pendingImportPath === "")
            return false
        if (typeof recipeMgr.inspectDeploymentPackageDetailed === "function") {
            if (typeof recipeMgr.inspectDeploymentPackageWithRuntime
                    === "function") {
                importInspection =
                        recipeMgr.inspectDeploymentPackageWithRuntime(
                            pendingImportPath,
                            root.installedPlugins || ({}),
                            runtimeEnvironmentSnapshot(),
                            root.pendingRuntimeConfirmationIds) || ({})
            } else {
                importInspection = recipeMgr.inspectDeploymentPackageDetailed(
                            pendingImportPath,
                            root.installedPlugins || ({})) || ({})
            }
        } else {
            importInspection = recipeMgr.inspectDeploymentPackage(
                        pendingImportPath, []) || ({})
        }
        rebuildImportBindingModel(importInspection, preserveBindings === true)
        if (importInspection.ok !== true) {
            statusText = importInspection.error || recipeMgr.lastError
                    || Language.text("部署包检查失败")
            return false
        }
        statusText = Language.text("部署包检查通过，请确认现场绑定")
        return true
    }

    function importBindingKey(connectionName, field) {
        return String(connectionName || "") + "\u001f" + String(field || "")
    }

    function rebuildImportBindingModel(report, preserveValues) {
        const previousValues = ({})
        if (preserveValues === true) {
            for (var oldIndex = 0; oldIndex < importBindingModel.count;
                 ++oldIndex) {
                const oldRow = importBindingModel.get(oldIndex)
                previousValues[importBindingKey(
                                   oldRow.connectionName,
                                   oldRow.field)] = String(oldRow.value || "")
            }
        }
        importBindingModel.clear()
        var siteRows = report && report.siteRequirements
                ? report.siteRequirements : []
        var credentialRows = report && report.credentialRequirements
                ? report.credentialRequirements : []
        for (var i = 0; i < siteRows.length; ++i) {
            var requirement = siteRows[i] || ({})
            var fields = requirement.fields || []
            for (var j = 0; j < fields.length; ++j) {
                importBindingModel.append({
                    connectionName: String(requirement.name || ""),
                    field: String(fields[j] || ""),
                    value: previousValues[importBindingKey(
                              requirement.name,
                              fields[j])] || ""
                })
            }
        }
        for (var k = 0; k < credentialRows.length; ++k) {
            var credential = credentialRows[k] || ({})
            var path = String(credential.path || "")
            var match = path.match(/connections\[([0-9]+)\]/)
            var index = match ? parseInt(match[1], 10) : -1
            var connectionName = String(credential.connectionName || "").trim()
            if (connectionName === "" && index >= 0) {
                for (var n = 0; n < siteRows.length; ++n) {
                    if (String(siteRows[n].name || "") !== ""
                            && n === index) {
                        connectionName = String(siteRows[n].name)
                        break
                    }
                }
                if (connectionName === "" && index < siteRows.length)
                    connectionName = String(siteRows[index].name || "")
                if (connectionName === "")
                    connectionName = "connection-" + (index + 1)
            }
            importBindingModel.append({
                connectionName: connectionName,
                field: String(credential.field || ""),
                value: previousValues[importBindingKey(
                          connectionName,
                          credential.field)] || ""
            })
        }
    }

    // ---- 现场绑定配置档与导入预览（第 161 轮）----

    function supportsBindingPreview() {
        return recipeMgr !== null
                && typeof recipeMgr.previewDeploymentBindings === "function"
                && typeof recipeMgr.importDeploymentWithProfile === "function"
    }

    function loadBindingProfiles() {
        if (!recipeMgr
                || typeof recipeMgr.listSiteBindingProfiles !== "function")
            return false
        var result = recipeMgr.listSiteBindingProfiles() || ({})
        if (result.ok !== true) {
            bindingProfiles = []
            const message = String(result.error || recipeMgr.lastError
                                   || Language.text("配置档列表读取失败"))
            bindingProfileLoadError = Language.status(message)
            if (selectedBindingProfileId !== "") {
                selectedBindingProfileId = ""
                selectedBindingProfileLabel = ""
                bindingProfileRevision = ""
                clearSecretBindingInputs()
            }
            return false
        }
        bindingProfileLoadError = ""
        var profiles = result.profiles || []
        bindingProfiles = profiles
        if (selectedBindingProfileId !== "") {
            var found = false
            for (var i = 0; i < profiles.length; ++i) {
                if (String((profiles[i] || ({})).id || "")
                        === String(selectedBindingProfileId)) {
                    found = true
                    selectedBindingProfileLabel =
                            String((profiles[i] || ({})).label || "")
                    break
                }
            }
            if (!found) {
                // 当前选中的配置档被删除：回到手动填写并提示。
                selectedBindingProfileId = ""
                selectedBindingProfileLabel = ""
                bindingProfileRevision = ""
                clearSecretBindingInputs()
                bindingPreviewError = Language.text(
                    "当前选中的配置档已被删除，已回到手动填写")
                bindingPreviewErrorIsError = true
            }
        }
        return true
    }

    function applyBindingProfileSelection(profileId, force) {
        const target = String(profileId || "")
        if (force !== true
                && target === String(selectedBindingProfileId || "")
                && bindingPreviewRows.length > 0)
            return
        selectedBindingProfileId = target
        selectedBindingProfileLabel = ""
        for (var i = 0; i < bindingProfiles.length; ++i) {
            var item = bindingProfiles[i] || ({})
            if (String(item.id || "") === target) {
                selectedBindingProfileLabel = String(item.label || "")
                break
            }
        }
        // 切换配置档必须清空凭据临时输入
        clearSecretBindingInputs()
        bindingPreviewTimer.stop()
        refreshBindingPreview()
    }

    function selectBindingProfile(profileId) {
        root.applyBindingProfileSelection(profileId, false)
    }

    function selectBindingProfileForced(profileId) {
        root.applyBindingProfileSelection(profileId, true)
    }

    function clearSecretBindingInputs() {
        secretBindingInputs = ({})
    }

    function resetBindingPreviewState() {
        bindingPreviewTimer.stop()
        manualBindingOverrides = ({})
        secretBindingInputs = ({})
        bindingPreviewResult = ({})
        root.setBindingPreviewRows([])
        bindingPackageChecksum = ""
        bindingProfileRevision = ""
        bindingProfileLoadError = ""
        bindingPreviewError = ""
        bindingPreviewErrorIsError = true
    }

    // 预览结果里的行统一带上 UI 需要的显示字段。
    function buildBindingPreviewRows(rows) {
        var result = []
        var list = rows || []
        for (var i = 0; i < list.length; ++i) {
            var row = list[i] || ({})
            var descriptor = row.descriptor || ({})
            var secret = row.secret === true
            result.push({
                connectionName: String(row.connectionName || ""),
                connectionIndex: Number(row.connectionIndex !== undefined
                                      ? row.connectionIndex : -1),
                type: String(row.type || ""),
                providerId: String(row.providerId || ""),
                field: String(row.field || ""),
                label: String(row.label || row.field || ""),
                descriptor: descriptor,
                required: row.required === true,
                secret: secret,
                site: row.site === true,
                status: String(row.status || "missing"),
                source: String(row.source || "none"),
                // secret 行后端不回传明文，这里也绝不回显。
                value: secret ? "" : row.value,
                provided: row.provided === true,
                masked: row.masked === true || secret,
                opaque: row.opaque === true,
                message: String(row.message || "")
            })
        }
        return result
    }

    function bindingPreviewRowKey(row, index) {
        const item = row || ({})
        return String(index) + "\u001f"
                + String(item.connectionIndex !== undefined
                         ? item.connectionIndex : -1) + "\u001f"
                + String(item.connectionName || "") + "\u001f"
                + String(item.type || "") + "\u001f"
                + String(item.providerId || "") + "\u001f"
                + String(item.field || "")
    }

    function syncBindingPreviewModel(rows) {
        const next = rows || []
        const nextKeyByRow = []
        const nextRowByKey = {}
        var sameOrder = next.length === bindingPreviewModel.count
        for (var i = 0; i < next.length; ++i) {
            const key = root.bindingPreviewRowKey(next[i], i)
            nextKeyByRow.push(key)
            nextRowByKey[key] = next[i]
            if (sameOrder) {
                const current = bindingPreviewModel.get(i) || ({})
                if (String(current.rowKey || "") !== key)
                    sameOrder = false
            }
        }
        if (!sameOrder) {
            bindingPreviewModel.clear()
            bindingPreviewByKey = nextRowByKey
            for (var rowIndex = 0;
                 rowIndex < nextKeyByRow.length; ++rowIndex)
                bindingPreviewModel.append({ rowKey: nextKeyByRow[rowIndex] })
            return
        }
        bindingPreviewByKey = nextRowByKey
    }

    function setBindingPreviewRows(rows) {
        bindingPreviewRows = rows || []
        root.syncBindingPreviewModel(bindingPreviewRows)
    }

    function refreshBindingPreview() {
        if (!supportsBindingPreview())
            return false
        if (pendingImportPath === "")
            return false
        var result = recipeMgr.previewDeploymentBindings(
                    pendingImportPath,
                    root.installedPlugins || ({}),
                    String(selectedBindingProfileId || ""),
                    root.effectiveManualBindings(),
                    runtimeEnvironmentSnapshot(),
                    root.pendingRuntimeConfirmationIds || []) || ({})
        if (result.ok !== true) {
            bindingPreviewResult = ({})
            root.setBindingPreviewRows([])
            bindingPackageChecksum = ""
            bindingProfileRevision = ""
            const message = String(result.error || recipeMgr.lastError
                                   || Language.text("现场绑定预览失败"))
            bindingPreviewError = Language.status(message)
            bindingPreviewErrorIsError = true
            return false
        }
        bindingPreviewResult = result
        root.setBindingPreviewRows(root.buildBindingPreviewRows(result.rows))
        bindingPackageChecksum = String(result.packageChecksum || "")
        bindingProfileRevision = String(result.profileRevision || "")
        if (selectedBindingProfileId !== "")
            selectedBindingProfileLabel = String(result.profileLabel || "")
        bindingPreviewError = ""
        bindingPreviewErrorIsError = false
        // 预览自带运行依赖检查结果，沿用它
        if (result.inspection && Object.keys(result.inspection).length > 0)
            importInspection = result.inspection
        return true
    }

    function manualBindingValue(connectionName, field) {
        const connection = String(connectionName || "")
        const key = String(field || "")
        const values = manualBindingOverrides || ({})
        if (!Object.prototype.hasOwnProperty.call(values, connection))
            return undefined
        const entry = values[connection] || ({})
        if (!Object.prototype.hasOwnProperty.call(entry, key))
            return undefined
        return entry[key]
    }

    function setManualBindingValue(connectionName, field, value) {
        const connection = String(connectionName || "")
        const key = String(field || "")
        if (connection === "" || key === "")
            return
        const next = {}
        const source = manualBindingOverrides || ({})
        for (var name in source)
            next[name] = source[name]
        const entry = {}
        const existing = next[connection] || ({})
        for (var existingKey in existing)
            entry[existingKey] = existing[existingKey]
        if (value === undefined || value === null || value === "") {
            // 删除覆盖键，让配置档值重新生效；不要传空字符串冒充。
            delete entry[key]
        } else {
            entry[key] = value
        }
        if (Object.keys(entry).length === 0) {
            delete next[connection]
        } else {
            next[connection] = entry
        }
        manualBindingOverrides = next
    }

    function setSecretBindingValue(connectionName, field, value) {
        const connection = String(connectionName || "")
        const key = String(field || "")
        if (connection === "" || key === "")
            return
        const next = {}
        const source = secretBindingInputs || ({})
        for (var name in source)
            next[name] = source[name]
        const entry = {}
        const existing = next[connection] || ({})
        for (var existingKey in existing)
            entry[existingKey] = existing[existingKey]
        if (value === undefined || value === null || value === "") {
            delete entry[key]
        } else {
            entry[key] = String(value)
        }
        if (Object.keys(entry).length === 0) {
            delete next[connection]
        } else {
            next[connection] = entry
        }
        secretBindingInputs = next
    }

    // 提交给后端的 manualBindings：非凭据手工覆盖 + 本次输入的凭据。
    // 凭据只在这里合并一次，绝不写进状态文本、摘要或日志。
    function effectiveManualBindings() {
        const merged = {}
        const overrides = manualBindingOverrides || ({})
        for (var overrideName in overrides) {
            const overrideEntry = {}
            const sourceOverride = overrides[overrideName] || ({})
            for (var overrideKey in sourceOverride)
                overrideEntry[overrideKey] = sourceOverride[overrideKey]
            if (Object.keys(overrideEntry).length > 0)
                merged[overrideName] = overrideEntry
        }
        const secrets = secretBindingInputs || ({})
        for (var secretName in secrets) {
            const secretEntry = {}
            const existing = merged[secretName] || ({})
            for (var existingKey in existing)
                secretEntry[existingKey] = existing[existingKey]
            const sourceEntry = secrets[secretName] || ({})
            for (var secretKey in sourceEntry)
                secretEntry[secretKey] = sourceEntry[secretKey]
            if (Object.keys(secretEntry).length > 0)
                merged[secretName] = secretEntry
        }
        return merged
    }

    function secretBindingValue(connectionName, field) {
        const connection = String(connectionName || "")
        const key = String(field || "")
        const values = secretBindingInputs || ({})
        if (!Object.prototype.hasOwnProperty.call(values, connection))
            return ""
        const entry = values[connection] || ({})
        if (!Object.prototype.hasOwnProperty.call(entry, key))
            return ""
        return String(entry[key] || "")
    }

    // 字段标签：优先用描述符自带的 zh/en 标签，其次用后端回传的 label。
    function bindingRowLabel(row) {
        const item = row || ({})
        const descriptor = item.descriptor || ({})
        const labels = descriptor.labels
        if (labels && typeof labels === "object") {
            const key = Language.language
            if (labels[key] !== undefined && labels[key] !== null
                    && String(labels[key]) !== "")
                return String(labels[key])
        }
        if (descriptor.label !== undefined && descriptor.label !== null
                && String(descriptor.label) !== "")
            return String(descriptor.label)
        return String(item.label || item.field || "")
    }

    function bindingRowStatusText(status) {
        switch (String(status || "")) {
        case "matched":
            return Language.text("匹配")
        case "manual":
            return Language.text("手工")
        case "missing":
            return Language.text("缺失")
        case "conflict":
            return Language.text("冲突")
        case "unsupported":
            return Language.text("不支持")
        default:
            return String(status || Language.text("未知"))
        }
    }

    function bindingRowStatusTone(status) {
        switch (String(status || "")) {
        case "matched":
            return "success"
        case "manual":
            return "accent"
        case "missing":
            return "warning"
        case "conflict":
            return "danger"
        case "unsupported":
            return "neutral"
        default:
            return "neutral"
        }
    }

    function bindingRowSourceText(source) {
        switch (String(source || "")) {
        case "profile":
            return Language.text("配置档")
        case "manual":
            return Language.text("手工填写值")
        default:
            return Language.text("未配置")
        }
    }

    function bindingRowDescriptorType(descriptor) {
        const field = descriptor || ({})
        const type = String(field.type || "string")
        if (type === "password")
            return "password"
        if (type === "number" || type === "boolean" || type === "select"
                || type === "serialPort")
            return type
        return "string"
    }

    function bindingRowSelectOptions(descriptor) {
        const field = descriptor || ({})
        var values = []
        var labels = []
        var options = field.options
        if (!options || typeof options.length !== "number")
            return { values: values, labels: labels }
        for (var i = 0; i < options.length; ++i) {
            const option = options[i]
            if (option !== null && typeof option === "object") {
                const value = option.value
                values.push(value)
                var label = ""
                if (option.labels && typeof option.labels === "object") {
                    const localized = option.labels[Language.language]
                    if (localized !== undefined && localized !== null
                            && String(localized) !== "")
                        label = String(localized)
                }
                if (label === "" && option.label !== undefined
                        && option.label !== null && String(option.label) !== "")
                    label = Language.text(String(option.label))
                if (label === "")
                    label = value !== undefined && value !== null
                            ? String(value) : ""
                labels.push(label)
            } else {
                values.push(option)
                labels.push(String(option))
            }
        }
        return { values: values, labels: labels }
    }

    function bindingRowSelectIndex(descriptor, value) {
        const options = root.bindingRowSelectOptions(descriptor)
        for (var i = 0; i < options.values.length; ++i) {
            const left = options.values[i]
            if (typeof left === "boolean" || typeof value === "boolean") {
                if (left === value)
                    return i
                continue
            }
            if (String(left) === String(value))
                return i
        }
        return -1
    }

    function bindingRowCurrentValue(row) {
        const item = row || ({})
        const manual = root.manualBindingValue(item.connectionName, item.field)
        if (manual !== undefined)
            return manual
        if (item.secret === true)
            return ""
        return item.value
    }

    function bindingRowIsManual(row) {
        const item = row || ({})
        return root.manualBindingValue(item.connectionName, item.field) !== undefined
    }

    // 从当前预览行生成"可保存为配置档"的候选绑定：
    // 按连接身份合并字段，只取描述符声明的非凭据 site 行；
    // opaque、冲突行不复制，尚未回刷的手工值也要纳入。
    function bindingSeedBindings() {
        var result = []
        var grouped = {}
        var rows = root.bindingPreviewRows || []
        for (var i = 0; i < rows.length; ++i) {
            var row = rows[i] || ({})
            if (row.secret === true || row.opaque === true)
                continue
            if (row.site !== true)
                continue
            if (row.status === "conflict" || row.status === "unsupported")
                continue
            var value = root.bindingRowCurrentValue(row)
            if (value === undefined || value === null || value === "")
                continue
            var connectionName = String(row.connectionName || "")
            var type = String(row.type || "")
            var providerId = String(row.providerId || "")
            var field = String(row.field || "")
            if (connectionName === "" || type === "" || field === "")
                continue
            var identity = connectionName + "\u001f" + type
                    + "\u001f" + providerId
            var binding = grouped[identity]
            if (!binding) {
                binding = {
                    connectionName: connectionName,
                    type: type,
                    providerId: providerId,
                    values: {}
                }
                grouped[identity] = binding
                result.push(binding)
            }
            binding.values[field] = value
        }
        return result
    }

    // 文本输入用 300ms 防抖，避免每敲一个字都写一条访问审计。
    function scheduleBindingPreviewRefresh() {
        if (!root.supportsBindingPreview())
            return
        bindingPreviewTimer.restart()
    }

    function bindingPreviewSummaryText() {
        if (!root.bindingPreviewSupported)
            return ""
        var parts = []
        parts.push(String(root.bindingPreviewRowCount) + " "
                   + Language.text("绑定行"))
        parts.push(Language.text("匹配数") + " " + String(root.bindingPreviewMatchedCount))
        parts.push(Language.text("手工数") + " " + String(root.bindingPreviewManualCount))
        return parts.join(" · ")
    }


    function runtimeRequirementConfirmed(id) {
        const target = String(id || "").toLowerCase()
        for (var i = 0; i < pendingRuntimeConfirmationIds.length; ++i) {
            if (String(pendingRuntimeConfirmationIds[i] || "").toLowerCase()
                    === target)
                return true
        }
        return false
    }

    function setRuntimeRequirementConfirmed(id, confirmed) {
        const target = String(id || "").trim()
        if (target === "")
            return false
        const folded = target.toLowerCase()
        const next = []
        for (var i = 0; i < pendingRuntimeConfirmationIds.length; ++i) {
            const existing = String(pendingRuntimeConfirmationIds[i] || "")
            if (existing.toLowerCase() !== folded)
                next.push(existing)
        }
        if (confirmed === true)
            next.push(target)
        pendingRuntimeConfirmationIds = next
        refreshDeploymentInspection(true)
        // 运行依赖人工确认后必须重新预览/检查绑定。
        if (root.supportsBindingPreview())
            root.refreshBindingPreview()
        return true
    }

    function runtimeRequirementStatusText(status) {
        switch (String(status || "")) {
        case "passed":
            return Language.text("通过")
        case "manual":
            return Language.text("待人工确认")
        case "missing":
            return Language.text("缺失")
        case "mismatch":
            return Language.text("不匹配")
        case "unavailable":
            return Language.text("不可用")
        case "unverified":
            return Language.text("无法核验")
        default:
            return String(status || Language.text("未知"))
        }
    }

    function runtimeRequirementStatusTone(status) {
        switch (String(status || "")) {
        case "passed":
            return "success"
        case "manual":
        case "unverified":
            return "warning"
        default:
            return "danger"
        }
    }

    function runtimeRequirementDescription(requirement) {
        const item = requirement || ({})
        return typeof item.description === "string"
                ? item.description.trim() : ""
    }

    function runtimeRequirementExpectedText(requirement) {
        const item = requirement || ({})
        if (!Object.prototype.hasOwnProperty.call(item, "expected")
                || item.expected === undefined)
            return ""
        if (typeof item.expected === "string")
            return item.expected
        try {
            return JSON.stringify(item.expected)
        } catch (error) {
            return String(item.expected)
        }
    }

    function runtimeRequirementMessage(requirement) {
        const item = requirement || ({})
        const kind = String(item.kind || "")
        const status = String(item.status || "")
        const id = String(item.id || "")
        const name = String(item.name || id)
        const target = String(item.target || "")
        if (status === "passed") {
            if (kind === "ocrLanguage") {
                return Language.text(
                            String(item.actualSha256 || "") !== ""
                            ? "OCR 语言包及哈希校验通过："
                            : "OCR 语言包已安装：") + target
            }
            if (kind === "capability") {
                return Language.text(item.confirmed === true
                            ? "运行能力已由人工确认："
                            : "运行能力核验通过：") + target
            }
            if (kind === "manual")
                return Language.text("人工确认已完成：") + name
            return Language.text("未知运行依赖已人工确认：") + kind
        }
        if (status === "manual") {
            return kind === "manual"
                    ? Language.text("运行依赖需人工确认：") + name
                    : Language.text("未知运行依赖类型 ") + kind
                      + Language.text("，需人工确认")
        }
        if (status === "missing") {
            if (kind === "ocrLanguage")
                return Language.text("缺少 OCR 语言包：") + target
            if (kind === "capability")
                return Language.text("目标工位未报告能力：") + target
        }
        if (status === "mismatch") {
            if (kind === "capability")
                return Language.text("运行能力 ") + target
                        + Language.text(" 不匹配")
            if (kind === "ocrLanguage")
                return Language.text("OCR 语言包哈希不匹配：") + target
        }
        if (status === "unavailable") {
            if (kind === "ocrLanguage")
                return Language.text("目标工位 OCR 运行环境不可用")
            if (kind === "capability")
                return Language.text("目标工位能力不可用：") + target
        }
        if (status === "unverified")
            return Language.text("无法核验") + " · " + (target !== "" ? target : name)
        return Language.text("运行依赖定义无效")
    }

    // 绑定问题的文案：后端给出的是中文句子，用 Language.status 做片段替换，
    // 连接名/字段名保持原文。
    function bindingIssueMessage(issue) {
        const item = issue || ({})
        const message = String(item.message || "")
        if (message === "")
            return ""
        return Language.status(message)
    }

    function importIssueMessage(issue) {
        const item = issue || ({})
        const code = String(item.code || "")
        if (code.indexOf("bindings.") === 0)
            return root.bindingIssueMessage(item)
        if (code.indexOf("dependencies.runtime.") === 0) {
            const id = String(item.id || "")
            for (var i = 0; i < root.importRuntimeRequirements.length; ++i) {
                const requirement = root.importRuntimeRequirements[i] || ({})
                if (String(requirement.id || "") === id)
                    return runtimeRequirementMessage(requirement)
            }
            switch (code) {
            case "dependencies.runtime.invalidList":
                return Language.text("运行依赖必须是数组")
            case "dependencies.runtime.tooMany":
                return Language.text("运行依赖最多允许 128 项")
            case "dependencies.runtime.invalidEntry":
                return Language.text("运行依赖项必须是对象")
            case "dependencies.runtime.id.invalid":
                return Language.text("稳定 ID 只允许字母、数字、点、下划线和连字符，长度 1–128")
            case "dependencies.runtime.id.duplicate":
                return Language.text("稳定 ID 重复") + "：" + id
            default:
                return Language.text("运行依赖定义无效")
            }
        }
        return String(item.message || "")
    }

    function setImportBindingValue(index, value) {
        if (index < 0 || index >= importBindingModel.count)
            return
        importBindingModel.setProperty(index, "value", String(value))
    }

    function importSiteBindings() {
        var result = ({})
        for (var i = 0; i < importBindingModel.count; ++i) {
            var row = importBindingModel.get(i)
            var connection = String(row.connectionName || "").trim()
            var field = String(row.field || "").trim()
            var value = String(row.value || "").trim()
            if (connection === "" || field === "" || value === "")
                continue
            var existing = result[connection] || ({})
            existing[field] = value
            result[connection] = existing
        }
        return result
    }

    function confirmDeploymentImport() {
        if (!recipeMgr || pendingImportPath === "") {
            statusText = Language.text("请先检查部署包")
            return false
        }
        if (root.supportsBindingPreview() && !root.importAllowed) {
            statusText = root.bindingPreviewError !== ""
                    ? root.bindingPreviewError
                    : Language.text("请先解决阻塞项后再导入。")
            return false
        }
        if (deploymentIssueBlockers.length > 0) {
            statusText = Language.text("部署包存在阻塞项，不能导入")
            return false
        }
        var result = ({})
        if (root.supportsBindingPreview()) {
            // 新流程：带预览令牌确认，包或配置档变化时后端会拒绝。
            result = recipeMgr.importDeploymentWithProfile(
                        pendingImportPath,
                        root.installedPlugins || ({}),
                        String(root.selectedBindingProfileId || ""),
                        root.effectiveManualBindings(),
                        runtimeEnvironmentSnapshot(),
                        root.pendingRuntimeConfirmationIds || [],
                        String(root.bindingPackageChecksum || ""),
                        String(root.bindingProfileRevision || "")) || ({})
        } else if (typeof recipeMgr.importDeploymentPackageWithRuntime === "function") {
            result = recipeMgr.importDeploymentPackageWithRuntime(
                        pendingImportPath,
                        root.installedPlugins || ({}),
                        importSiteBindings(),
                        runtimeEnvironmentSnapshot(),
                        root.pendingRuntimeConfirmationIds) || ({})
        } else if (typeof recipeMgr.importDeploymentPackageDetailed === "function") {
            result = recipeMgr.importDeploymentPackageDetailed(
                        pendingImportPath, root.installedPlugins || ({}),
                        importSiteBindings()) || ({})
        } else {
            result = recipeMgr.importDeploymentPackage(
                        pendingImportPath, [], importSiteBindings()) || ({})
        }
        importInspection = result.inspection || importInspection
        if (result.ok !== true) {
            const code = String(result.code || "")
            if (code === "package_changed" || code === "profile_changed") {
                // 包或配置档变了：不关弹窗，允许重新预览。
                const message = String(result.error || recipeMgr.lastError
                                       || Language.text("部署包在预览后已发生变化，请重新预览"))
                if (code === "profile_changed")
                    loadBindingProfiles()
                bindingPreviewError = Language.status(message)
                bindingPreviewErrorIsError = true
                // 失效的预览令牌不能继续用于再次确认。
                bindingPackageChecksum = ""
                bindingProfileRevision = ""
                statusText = bindingPreviewError
                return false
            }
            if (code === "not_ready") {
                const message = String(result.error || recipeMgr.lastError
                                       || Language.text("部署包仍有阻塞项，不能导入"))
                bindingPreviewError = Language.status(message)
                bindingPreviewErrorIsError = true
                bindingPackageChecksum = ""
                statusText = bindingPreviewError
                return false
            }
            statusText = Language.status(String(result.error || recipeMgr.lastError
                                                || Language.text("部署包导入失败")))
            // 失败保留本档非凭据输入；凭据只保留到本次弹窗生命周期结束。
            return false
        }
        deploymentImportPopup.close()
        // 关闭弹窗时清空凭据临时输入，绝不进入状态文本/摘要/日志。
        clearSecretBindingInputs()
        reloadRecipes()
        var importedId = String(result.recipeId || "")
        if (importedId !== "")
            selectRecipe(importedId)
        var missing = result.missingSiteBindings || []
        var summary = root.bindingPreviewSummaryText()
        statusText = missing.length > 0
                ? Language.text("部署包已导入，仍有连接缺少现场绑定：")
                  + missing.join(Language.english ? ", " : "、")
                : Language.text("部署包已导入，已创建草稿配方并恢复附件")
                + (summary !== "" ? " · " + summary : "")
        return true
    }

    function backupInstallationToPath(path) {
        if (!recipeMgr || path === "")
            return false
        if (typeof recipeMgr.backupInstallation !== "function") {
            statusText = Language.text("当前配方管理器不支持整站备份")
            return false
        }
        var result = recipeMgr.backupInstallation(path) || ({})
        if (result.ok !== true) {
            statusText = result.error || recipeMgr.lastError
                    || Language.text("工位备份失败")
            return false
        }
        statusText = Language.text("工位备份已生成：") + path
                + (Language.english ? " (" : "（")
                + Number(result.recipeCount || 0) + " "
                + Language.text("个配方，")
                + Number(result.releaseCount || 0) + " "
                + Language.text("个发布版本）")
        return true
    }

    function requestRestoreInstallation(path) {
        if (path === "")
            return
        pendingRestorePath = path
        restoreConfirm.open()
    }

    function confirmRestoreInstallation() {
        restoreConfirm.close()
        var path = pendingRestorePath
        pendingRestorePath = ""
        restoreInstallationFromPath(path)
    }

    function restoreInstallationFromPath(path) {
        if (!recipeMgr || path === "")
            return false
        if (typeof recipeMgr.restoreInstallation !== "function") {
            statusText = Language.text("当前配方管理器不支持整站备份")
            return false
        }
        var result = recipeMgr.restoreInstallation(path) || ({})
        if (result.ok !== true) {
            statusText = result.error || recipeMgr.lastError
                    || Language.text("恢复工位配置失败")
            return false
        }
        newRecipe()
        reloadRecipes()
        statusText = Language.text("工位配置已恢复：")
                + Number(result.recipeCount || 0) + " "
                + Language.text("个配方，")
                + Number(result.releaseCount || 0) + " "
                + Language.text("个发布版本")
        return true
    }

    Component.onCompleted: {
        reloadRecipes()
        refreshProductionTemplates()
    }
    onProductionStoreChanged: refreshProductionTemplates()

    Connections {
        target: root.recipeMgr
        function onRecipesChanged() { root.reloadRecipes() }
    }

    Connections {
        target: root.productionStore
        function onDataQueryFinished(requestId, ok, result, error) {
            root.handleProductionTemplateQuery(requestId, ok, result, error)
        }
        function onConnectionStateChanged() {
            if (root.productionStore
                    && root.productionStore.connected === true)
                root.refreshProductionTemplates()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 20
        anchors.rightMargin: 20
        anchors.topMargin: 20
        anchors.bottomMargin: 20
        spacing: 14

        FluentPageHeader {
            title: Language.text("整机配方")
            section: Language.text("生产")
            subtitle: Language.text("保存、发布并应用整机配方")
            iconName: "recipes"

            FluentStatusPill {
                status: root.executionActive ? "run" : "idle"
                text: root.executionActive ? Language.text("运行中") : Language.text("未运行")
            }
            ActionButton {
                label: Language.text("刷新")
                iconName: "refresh"
                onClicked: {
                    if (root.recipeMgr)
                        root.recipeMgr.refresh()
                    root.reloadRecipes()
                    root.refreshProductionTemplates()
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 14

            Rectangle {
                Layout.preferredWidth: 264
                Layout.fillHeight: true
                color: Theme.panel
                radius: Theme.cardRadius
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 10

                    FluentPanelHeader {
                        title: Language.text("产品配方")
                        meta: String(recipeModel.count)

                        ActionButton {
                            label: Language.text("新建")
                            iconName: "plus"
                            compactButton: true
                            visible: root.canEdit && recipeModel.count > 0
                            onClicked: root.newRecipe()
                        }
                    }

                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: visible
                        visible: recipeModel.count > 0
                        model: recipeModel
                        clip: true
                        spacing: 2
                        ScrollBar.vertical: FluentScrollBar { }

                        delegate: FluentListItem {
                            id: recipeRow
                            required property string recipeId
                            required property string recipeName
                            required property string productCode
                            required property string status
                            required property int version
                            required property string updatedAt
                            width: ListView.view.width
                            title: recipeRow.recipeName
                            subtitle: (recipeRow.productCode === "" ? Language.text("未设置料号") : recipeRow.productCode)
                                      + " · v" + recipeRow.version + " · " + root.shortTimestamp(recipeRow.updatedAt)
                            tagText: recipeRow.status === "published" ? Language.text("已发布") : Language.text("草稿")
                            tagTone: recipeRow.status === "published" ? "success" : "warning"
                            markStatus: recipeRow.status === "published" ? "ok" : "busy"
                            selected: root.selectedRecipeId === recipeRow.recipeId
                            onActivated: root.selectRecipe(recipeRow.recipeId)
                        }
                    }

                    FluentEmptyState {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
                        visible: recipeModel.count === 0
                        iconName: "recipes"
                        title: Language.text("还没有整机配方")
                        description: Language.text("可从当前整机状态创建第一个配方")
                        actionText: Language.text("新建配方")
                        actionVisible: root.canEdit
                        onActionTriggered: root.newRecipe()
                    }

                    Label {
                        Layout.fillWidth: true
                        text: root.recipeMgr && root.recipeMgr.storageDirectory
                              && root.recipeMgr.storageDirectory !== ""
                              ? Language.text("存储目录") + "：" + root.recipeMgr.storageDirectory
                              : ""
                        color: Theme.textMuted
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontMicro
                        elide: Text.ElideMiddle
                        visible: text !== ""
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: Theme.panel
                radius: Theme.cardRadius
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 8

                    ScrollView {
                        id: detailScroll
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: availableWidth
                        rightPadding: 10
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                        ScrollBar.vertical: FluentScrollBar {
                            parent: detailScroll
                            x: detailScroll.mirrored ? 0 : detailScroll.width - width
                            y: detailScroll.topPadding
                            height: detailScroll.availableHeight
                        }

                        ColumnLayout {
                            id: detailColumn
                            width: detailScroll.availableWidth
                            spacing: 16

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 10

                                Label {
                                    Layout.fillWidth: true
                                    text: root.selectedRecipeId === ""
                                          ? Language.text("新建整机配方")
                                          : root.currentRecipe
                                            ? String(root.currentRecipe.name || "")
                                            : ""
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontTitle
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }
                                FluentTag {
                                    visible: root.currentRecipe !== null
                                    text: root.currentRecipe && String(root.currentRecipe.status || "draft") === "published"
                                          ? Language.text("已发布") : Language.text("草稿")
                                    tone: root.currentRecipe && String(root.currentRecipe.status || "draft") === "published"
                                          ? "success" : "warning"
                                }
                                ActionButton {
                                    label: root.compactHeader ? "" : Language.text("载入并应用")
                                    iconName: root.compactHeader ? "check" : ""
                                    primary: true
                                    enabledButton: root.currentRecipe !== null && !root.executionActive
                                    onClicked: root.applySelectedRecipe()
                                    ToolTip.visible: hovered
                                    ToolTip.text: Language.text("载入并应用")
                                    ToolTip.delay: 450
                                }
                                ActionButton {
                                    label: root.compactHeader ? "" : Language.text("对比当前")
                                    iconName: root.compactHeader ? "search" : ""
                                    enabledButton: root.currentRecipe !== null
                                            && root.captureConfiguration !== null
                                    onClicked: root.diffSelectedRecipe()
                                    ToolTip.visible: hovered
                                    ToolTip.text: Language.text("对比当前")
                                    ToolTip.delay: 450
                                }
                            }

                            Label {
                                Layout.fillWidth: true
                                visible: root.currentRecipe !== null
                                text: Language.text("修改于") + " " + root.shortTimestamp(root.currentRecipe ? root.currentRecipe.updatedAt : "")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                            }

                            FluentDetailSection {
                                title: Language.text("基本信息")

                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: 2
                                    rowSpacing: 10
                                    columnSpacing: 14

                                    Label {
                                        Layout.preferredWidth: 72
                                        Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
                                        text: Language.text("配方名称")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.Medium
                                    }
                                    DetailField {
                                        id: recipeNameField
                                        objectName: "recipeNameField"
                                        fieldWidth: Theme.fieldWideWidth
                                        placeholderText: Language.text("例如：A 型壳体检测")
                                        readOnly: !root.canEdit
                                    }
                                    Label {
                                        Layout.preferredWidth: 72
                                        Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
                                        text: Language.text("产品料号")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.Medium
                                    }
                                    DetailField {
                                        id: productCodeField
                                        objectName: "productCodeField"
                                        fieldWidth: Theme.fieldMediumWidth
                                        placeholderText: Language.text("例如：PART-A-001")
                                        readOnly: !root.canEdit
                                    }
                                    Label {
                                        Layout.preferredWidth: 72
                                        Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
                                        text: Language.text("说明")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.Medium
                                    }
                                    DetailField {
                                        id: descriptionField
                                        objectName: "descriptionField"
                                        fieldWidth: Theme.fieldMaxWidth
                                        placeholderText: Language.text("该产品使用的工艺、治具或注意事项")
                                        readOnly: !root.canEdit
                                    }
                                }
                            }

                            FluentDetailSection {
                                title: Language.text("生产记录模板")
                                tagText: root.selectedProductionTemplateId + " v"
                                         + root.selectedProductionTemplateVersion
                                tagTone: root.productionTemplateTone
                                contentSpacing: 8

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10

                                    Label {
                                        Layout.preferredWidth: Math.max(72, implicitWidth)
                                        Layout.minimumWidth: implicitWidth
                                        Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
                                        text: Language.text("记录模板")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.Medium
                                    }
                                    FluentComboBox {
                                        objectName: "recipeProductionTemplateCombo"
                                        Layout.preferredWidth: 340
                                        Layout.maximumWidth: 420
                                        compact: true
                                        model: root.productionTemplateOptions
                                        textRole: "label"
                                        currentIndex: root.selectedProductionTemplateIndex
                                        enabled: root.canEdit
                                        accessibleLabel: Language.text("生产记录模板")
                                        onActivated: function(index) {
                                            var option =
                                                    root.productionTemplateOptions[index]
                                            if (!option)
                                                return
                                            root.selectedProductionTemplateId =
                                                    String(option.templateId)
                                            root.selectedProductionTemplateVersion =
                                                    Number(option.templateVersion)
                                            root.statusText =
                                                    Language.text("已选择记录模板：")
                                                    + String(option.label || "")
                                        }
                                    }
                                    Item { Layout.fillWidth: true }
                                    FluentButton {
                                        objectName: "recipeProductionTemplateRefresh"
                                        compact: true
                                        iconName: "refresh"
                                        label: Language.text("刷新模板")
                                        available: root.productionStore !== null
                                                   && root.productionStore !== undefined
                                        onClicked: root.refreshProductionTemplates()
                                    }
                                }

                                Label {
                                    Layout.fillWidth: true
                                    text: Language.text("发布时冻结模板 ID 与版本；旧配方缺省使用 default.workstation v1。")
                                    color: Theme.textSecondary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.Wrap
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: root.productionTemplateSummary
                                    color: root.productionTemplateTone === "warning"
                                           ? Theme.warning : Theme.textMuted
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontMicro
                                    wrapMode: Text.Wrap
                                }
                            }

                            FluentDetailSection {
                                visible: root.currentRecipe !== null
                                title: Language.text("版本与发布")
                                tagText: root.releaseStateText
                                tagTone: root.releaseStateTone
                                contentSpacing: 8

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2

                                        Label {
                                            Layout.fillWidth: true
                                            text: root.publishedVersion > 0
                                                  ? Language.text("当前生产版本") + " v"
                                                    + root.publishedVersion
                                                  : Language.text("尚无生产发布版本")
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontBody
                                            font.weight: Font.DemiBold
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: root.hasUnpublishedChanges
                                                  ? Language.text("编辑中的草稿不会进入生产，发布后生成新的不可变版本。")
                                                  : root.publishedVersion > 0
                                                    ? Language.text("当前草稿与生产版本一致；历史版本仅供追溯或回滚。")
                                                    : Language.text("完成发布前检查并发布后，操作员才可载入生产。")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            wrapMode: Text.Wrap
                                        }
                                    }

                                    FluentButton {
                                        objectName: "recipePreflightButton"
                                        compact: true
                                        iconName: "search"
                                        label: Language.text("发布前检查")
                                        available: root.selectedRecipeId !== ""
                                        onClicked: root.runPreflight()
                                    }
                                    ActionButton {
                                        objectName: "recipePublishVersionButton"
                                        label: Language.text("发布新版本")
                                        iconName: "check"
                                        primary: true
                                        visible: root.canPublish && root.currentRecipe !== null
                                        enabledButton: root.selectedRecipeId !== ""
                                        onClicked: root.publishSelectedRecipe()
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight:
                                        applyReportContent.implicitHeight + 16
                                    visible: root.lastApplyReport
                                             && Object.keys(root.lastApplyReport).length > 0
                                    radius: Theme.controlRadius
                                    color: root.lastApplyReport.ok === true
                                           ? Theme.successSoft : Theme.dangerSoft
                                    border.width: 1
                                    border.color: root.lastApplyReport.ok === true
                                                  ? Theme.success : Theme.danger

                                    ColumnLayout {
                                        id: applyReportContent
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        anchors.topMargin: 8
                                        spacing: 4

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 8
                                            FluentTag {
                                                text: root.lastApplyReport.ok === true
                                                      ? Language.text("应用成功")
                                                      : Language.text("应用失败")
                                                tone: root.lastApplyReport.ok === true
                                                      ? "success" : "danger"
                                            }
                                            FluentTag {
                                                visible: String(
                                                             root.lastApplyReport.stage
                                                             || "") !== ""
                                                         && root.lastApplyReport.stage
                                                            !== "complete"
                                                         && root.lastApplyReport.stage
                                                            !== "apply"
                                                text: root.applyStageLabel(
                                                          root.lastApplyReport.stage)
                                                tone: "warning"
                                            }
                                            FluentTag {
                                                visible: root.lastApplyReport.rolledBack === true
                                                         || String(
                                                             root.lastApplyReport.rollbackError
                                                             || "") !== ""
                                                         || root.lastApplyReport.stage
                                                            === "validation"
                                                text: root.lastApplyReport.rolledBack === true
                                                      ? Language.text("已自动回滚")
                                                      : String(
                                                            root.lastApplyReport.rollbackError
                                                            || "") !== ""
                                                        ? Language.text("回滚失败")
                                                        : Language.text("配置未变更")
                                                tone: root.lastApplyReport.rolledBack === true
                                                      ? "success"
                                                      : String(
                                                            root.lastApplyReport.rollbackError
                                                            || "") !== ""
                                                        ? "danger" : "neutral"
                                            }
                                            Item { Layout.fillWidth: true }
                                        }

                                        Label {
                                            Layout.fillWidth: true
                                            visible: String(
                                                         root.lastApplyReport.error
                                                         || "") !== ""
                                                     && root.lastApplyBlockers.length === 0
                                            text: String(root.lastApplyReport.error || "")
                                            color: Theme.danger
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            wrapMode: Text.Wrap
                                        }
                                        Repeater {
                                            model: root.lastApplyBlockers
                                            delegate: Label {
                                                required property var modelData
                                                Layout.fillWidth: true
                                                text: "• " + String(modelData.message || "")
                                                color: Theme.danger
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontCaption
                                                wrapMode: Text.Wrap
                                            }
                                        }
                                        Repeater {
                                            model: root.lastApplyReport.ok === true
                                                   ? root.lastApplyWarnings : []
                                            delegate: Label {
                                                required property var modelData
                                                Layout.fillWidth: true
                                                text: "• " + String(modelData.message || "")
                                                color: Theme.warning
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontCaption
                                                wrapMode: Text.Wrap
                                            }
                                        }
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: preflightContent.implicitHeight + 16
                                    visible: root.preflightResult
                                             && Object.keys(root.preflightResult).length > 0
                                    radius: Theme.controlRadius
                                    color: root.preflightStateTone === "danger"
                                           ? Theme.dangerSoft
                                           : root.preflightStateTone === "warning"
                                             ? Theme.warningSoft
                                             : root.preflightStateTone === "success"
                                               ? Theme.successSoft : Theme.surface
                                    border.width: 1
                                    border.color: root.preflightStateTone === "danger"
                                                  ? Theme.danger
                                                  : root.preflightStateTone === "warning"
                                                    ? Theme.warning : Theme.border

                                    ColumnLayout {
                                        id: preflightContent
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        anchors.topMargin: 8
                                        spacing: 4

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 8
                                            FluentTag {
                                                text: root.preflightStateText
                                                tone: root.preflightStateTone
                                            }
                                            Label {
                                                Layout.fillWidth: true
                                                text: Language.text("阻塞") + " "
                                                      + root.preflightBlockers.length
                                                      + " · " + Language.text("待确认") + " "
                                                      + root.preflightWarnings.length
                                                color: Theme.textMuted
                                                font.family: Theme.fontFamilyMono
                                                font.pixelSize: Theme.fontMicro
                                                horizontalAlignment: Text.AlignRight
                                            }
                                        }

                                        Repeater {
                                            model: root.preflightBlockers
                                            delegate: Label {
                                                required property var modelData
                                                Layout.fillWidth: true
                                                text: "• " + String(modelData.message || "")
                                                color: Theme.danger
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontCaption
                                                wrapMode: Text.Wrap
                                            }
                                        }
                                        Repeater {
                                            model: root.preflightWarnings
                                            delegate: Label {
                                                required property var modelData
                                                Layout.fillWidth: true
                                                text: "• " + String(modelData.message || "")
                                                color: Theme.warning
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontCaption
                                                wrapMode: Text.Wrap
                                            }
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("发布版本历史")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.DemiBold
                                    }
                                    Label {
                                        text: Language.text("共") + " "
                                              + root.releaseRows.length + " "
                                              + Language.text("个版本")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontMicro
                                    }
                                }

                                Label {
                                    Layout.fillWidth: true
                                    visible: root.releaseRows.length === 0
                                    text: Language.text("尚未生成发布版本。发布后会保留不可变快照与校验和。")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.Wrap
                                }

                                Repeater {
                                    model: root.releaseRows

                                    delegate: Rectangle {
                                        id: releaseRow
                                        required property var modelData

                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 44
                                        radius: Theme.controlRadius
                                        color: Number(modelData.version) === root.publishedVersion
                                               ? Theme.selection : Theme.surface
                                        border.width: 1
                                        border.color: Number(modelData.version) === root.publishedVersion
                                                      ? Theme.accentLine : Theme.border

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 8
                                            spacing: 8

                                            Label {
                                                Layout.preferredWidth: 48
                                                text: "v" + Number(releaseRow.modelData.version || 0)
                                                color: Theme.textPrimary
                                                font.family: Theme.fontFamilyMono
                                                font.pixelSize: Theme.fontCaption
                                                font.weight: Font.DemiBold
                                            }
                                            FluentTag {
                                                visible: Number(releaseRow.modelData.version)
                                                         === root.publishedVersion
                                                text: Language.text("当前发布")
                                                tone: "success"
                                            }
                                            FluentTag {
                                                visible: Number(
                                                             releaseRow.modelData.rollbackSourceVersion
                                                             || 0) > 0
                                                text: Language.text("回滚自") + " v"
                                                      + Number(
                                                          releaseRow.modelData.rollbackSourceVersion
                                                          || 0)
                                                tone: "warning"
                                            }
                                            FluentTag {
                                                visible: releaseRow.modelData.integrityOk === false
                                                text: Language.text("校验失败")
                                                tone: "danger"
                                            }

                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                spacing: 0

                                                Label {
                                                    Layout.fillWidth: true
                                                    text: root.shortTimestamp(
                                                              releaseRow.modelData.publishedAt || "")
                                                          + (String(
                                                                 releaseRow.modelData.publishedBy
                                                                 || "") !== ""
                                                             ? " · " + String(
                                                                   releaseRow.modelData.publishedBy)
                                                             : "")
                                                    color: Theme.textSecondary
                                                    font.family: Theme.fontFamily
                                                    font.pixelSize: Theme.fontCaption
                                                    elide: Text.ElideRight
                                                }
                                                Label {
                                                    Layout.fillWidth: true
                                                    text: String(
                                                              releaseRow.modelData.checksum
                                                              || "").substring(0, 12)
                                                    color: Theme.textMuted
                                                    font.family: Theme.fontFamilyMono
                                                    font.pixelSize: Theme.fontMicro
                                                    elide: Text.ElideRight
                                                }
                                            }

                                            FluentButton {
                                                objectName: "recipeRollbackButton-"
                                                              + Number(
                                                                  releaseRow.modelData.version || 0)
                                                compact: true
                                                kind: "secondary"
                                                label: Language.text("回滚")
                                                iconName: "history"
                                                available: root.canPublish
                                                           && releaseRow.modelData.integrityOk !== false
                                                           && Number(
                                                               releaseRow.modelData.version || 0)
                                                              !== root.publishedVersion
                                                onClicked: root.requestRollback(
                                                               Number(
                                                                   releaseRow.modelData.version
                                                                   || 0))
                                            }
                                        }
                                    }
                                }
                            }

                            FluentDetailSection {
                                visible: root.currentRecipe !== null
                                title: Language.text("部署与工位迁移")
                                tagText: root.selectedReleaseVersion > 0
                                         ? "v" + root.selectedReleaseVersion : ""
                                tagTone: "accent"
                                contentSpacing: 8

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8

                                    Label {
                                        Layout.preferredWidth: 72
                                        text: Language.text("发布版本")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.Medium
                                    }
                                    FluentComboBox {
                                        id: deployVersionCombo
                                        objectName: "recipeDeployVersionCombo"
                                        Layout.preferredWidth: 176
                                        Layout.maximumWidth: 176
                                        compact: true
                                        model: root.releaseOptions
                                        textRole: "label"
                                        currentIndex: root.selectedReleaseIndex
                                        enabled: root.releaseOptions.length > 0
                                        accessibleLabel: Language.text("部署发布版本")
                                        onActivated: function(index) {
                                            if (index >= 0 && index < root.releaseOptions.length)
                                                root.selectReleaseVersion(
                                                            root.releaseOptions[index].version)
                                        }
                                    }
                                    Item { Layout.fillWidth: true }
                                    FluentButton {
                                        objectName: "recipeExportDeploymentButton"
                                        compact: true
                                        iconName: "export"
                                        label: Language.text("导出部署包")
                                        available: root.canEdit
                                                   && root.selectedReleaseVersion > 0
                                        onClicked: deploymentExportDialog.open()
                                    }
                                    FluentButton {
                                        objectName: "recipeImportDeploymentButton"
                                        compact: true
                                        iconName: "folder"
                                        label: Language.text("检查并导入")
                                        available: root.canEdit
                                        onClicked: deploymentInspectDialog.open()
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8

                                    Label {
                                        Layout.fillWidth: true
                                        text: root.deploymentRequirementCount > 0
                                              ? Language.text("运行依赖") + " "
                                                + root.deploymentRequirementCount
                                                + " " + Language.text("项自定义声明")
                                              : Language.text("未配置额外运行依赖")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        wrapMode: Text.Wrap
                                    }
                                    FluentButton {
                                        objectName: "recipeDeploymentRequirementsButton"
                                        compact: true
                                        iconName: "configure"
                                        label: Language.text("编辑运行依赖")
                                        available: root.canEdit
                                        onClicked: root.openDeploymentRequirementsEditor()
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8

                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("部署包只携带配方、附件与依赖清单，不会导出连接端点或账号密码。")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        wrapMode: Text.Wrap
                                    }
                                    FluentButton {
                                        objectName: "recipeBackupInstallationButton"
                                        compact: true
                                        iconName: "save"
                                        label: Language.text("备份工位")
                                        available: root.canEdit
                                        onClicked: backupDialog.open()
                                    }
                                    FluentButton {
                                        objectName: "recipeRestoreInstallationButton"
                                        compact: true
                                        iconName: "history"
                                        label: Language.text("恢复工位")
                                        available: root.canEdit
                                        onClicked: restoreDialog.open()
                                    }
                                }

                                Label {
                                    objectName: "recipeDeploymentReport"
                                    Layout.fillWidth: true
                                    visible: text !== ""
                                    text: root.deploymentReportText
                                    color: root.deploymentReport.ok === true
                                           ? Theme.success : Theme.danger
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.Wrap
                                }
                            }

                            FluentDetailSection {
                                title: Language.text("配置快照")
                                tagText: root.currentRecipe ? "6 " + Language.text("个分组") : ""
                                contentSpacing: 2

                                GridLayout {
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignTop
                                    columns: root.stackDetailCards ? 1 : 2
                                    rowSpacing: 2
                                    columnSpacing: 24

                                    MetricRow {
                                        title: Language.text("相机")
                                        value: root.currentRecipe ? String(root.cameraCount) : "—"
                                    }
                                    MetricRow {
                                        title: Language.text("设备连接")
                                        value: root.currentRecipe ? String(root.connectionCount) : "—"
                                    }
                                    MetricRow {
                                        title: Language.text("算法")
                                        value: root.currentRecipe ? String(root.algorithmCount) : "—"
                                    }
                                    MetricRow {
                                        title: Language.text("全局变量")
                                        value: root.currentRecipe ? String(root.variableCount) : "—"
                                    }
                                    MetricRow {
                                        title: Language.text("状态机节点")
                                        value: root.currentRecipe ? String(root.stateCount) : "—"
                                    }
                                    MetricRow {
                                        title: Language.text("窗口脚本")
                                        value: root.currentRecipe ? String(root.windowScriptCount) : "—"
                                    }
                                }

                                Label {
                                    Layout.fillWidth: true
                                    Layout.topMargin: 8
                                    text: Language.text("“保存当前状态”会采集当前相机参数、标定、设备连接、算法、脚本、全局变量、布局、运动、状态机（含 IO 映射）和执行设置。")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.Wrap
                                }
                            }
                        }
                    }

                    FluentFormFooter {
                        statusText: Language.status(root.statusText)
                        statusTone: root.statusTone

                        ActionButton {
                            label: Language.text("保存当前状态")
                            iconName: "save"
                            visible: root.canEdit
                            onClicked: root.saveFromCurrentState()
                        }
                        ActionButton {
                            label: Language.text("发布新版本")
                            visible: root.canPublish && root.currentRecipe !== null
                                     && (root.publishedVersion <= 0
                                         || root.hasUnpublishedChanges)
                            onClicked: root.publishSelectedRecipe()
                        }
                        ActionButton {
                            label: Language.text("复制")
                            iconName: "copy"
                            visible: root.canEdit
                            enabledButton: root.currentRecipe !== null
                            onClicked: root.duplicateSelectedRecipe()
                        }
                        ActionButton {
                            label: Language.text("导出")
                            iconName: "export"
                            visible: root.canEdit
                            enabledButton: root.selectedRecipeId !== ""
                            onClicked: exportDialog.open()
                        }
                        ActionButton {
                            label: Language.text("导入")
                            iconName: "folder"
                            visible: root.canEdit
                            onClicked: importDialog.open()
                        }
                        ActionButton {
                            label: Language.text("删除配方")
                            danger: true
                            visible: root.canEdit
                            enabledButton: root.selectedRecipeId !== ""
                            onClicked: deleteConfirm.open()
                        }
                    }
                }
            }
        }
    }

    FileDialog {
        id: exportDialog
        title: Language.text("导出整机配方")
        fileMode: FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: [Language.text("整机配方") + " (*.json)"]
        onAccepted: root.exportSelectedRecipe(selectedFile)
    }

    DeploymentRequirementsDialog {
        id: deploymentRequirementsDialog
        requirements: root.deploymentRequirements
        onSaveRequested: function(requirements) {
            root.applyDeploymentRequirements(requirements)
        }
    }

    DeploymentBindingProfileDialog {
        id: deploymentBindingProfileDialog
        recipeMgr: root.recipeMgr
        connectionMgr: root.bindingConnectionMgr
        onProfileListChanged: {
            // 配置档列表变化后重新加载并刷新预览（修订号可能已变）。
            root.loadBindingProfiles()
            if (root.supportsBindingPreview()
                    && root.pendingImportPath !== "")
                root.scheduleBindingPreviewRefresh()
        }
        onProfileSelected: function(profileId) {
            root.selectBindingProfileForced(profileId)
        }
    }

    FileDialog {
        id: importDialog
        title: Language.text("导入整机配方")
        fileMode: FileDialog.OpenFile
        nameFilters: [Language.text("整机配方") + " (*.json)"]
        onAccepted: root.importRecipeFile(selectedFile)
    }

    FileDialog {
        id: deploymentExportDialog
        title: Language.text("导出部署包")
        fileMode: FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: [Language.text("部署包") + " (*.json)"]
        onAccepted: root.exportDeploymentPackageToPath(
                        ExportUtils.localPath(selectedFile))
    }

    FileDialog {
        id: deploymentInspectDialog
        title: Language.text("检查并导入部署包")
        fileMode: FileDialog.OpenFile
        nameFilters: [Language.text("部署包") + " (*.json)"]
        onAccepted: {
            var path = ExportUtils.localPath(selectedFile)
            var ok = root.inspectDeploymentPackagePath(path)
            if (ok || root.importBlockers.length > 0)
                deploymentImportPopup.open()
        }
    }

    FileDialog {
        id: backupDialog
        title: Language.text("备份工位配置")
        fileMode: FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: [Language.text("工位备份") + " (*.json)"]
        onAccepted: root.backupInstallationToPath(
                        ExportUtils.localPath(selectedFile))
    }

    FileDialog {
        id: restoreDialog
        title: Language.text("选择工位备份")
        fileMode: FileDialog.OpenFile
        nameFilters: [Language.text("工位备份") + " (*.json)"]
        onAccepted: root.requestRestoreInstallation(
                        ExportUtils.localPath(selectedFile))
    }

    Popup {
        id: deploymentImportPopup
        objectName: "recipeDeploymentImportPopup"
        width: Math.min(760, (Overlay.overlay ? Overlay.overlay.width : 1280) - 24)
        height: Math.min(700, (Overlay.overlay ? Overlay.overlay.height : 820) - 24)
        anchors.centerIn: Overlay.overlay
        modal: true
        closePolicy: Popup.CloseOnEscape
        padding: 20
        onClosed: {
            ocrLanguagePackDialog.close()
            // 关闭弹窗必须清空凭据临时输入，绝不进入状态文本/摘要/日志。
            root.clearSecretBindingInputs()
            bindingPreviewTimer.stop()
        }

        FluentPopupTransition {
            id: importPopupTransition
            target: deploymentImportPopup
            riseDistance: 12
        }
        enter: importPopupTransition.enterTransition
        exit: importPopupTransition.exitTransition

        background: Rectangle {
            color: Theme.panel
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }

        contentItem: ColumnLayout {
            id: importPopupLayout
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Label {
                    Layout.fillWidth: true
                    text: Language.text("导入部署包")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
                FluentTag {
                    text: root.deploymentIssueBlockers.length > 0
                          ? root.deploymentIssueBlockers.length + " "
                            + Language.text("项阻塞")
                          : root.deploymentIssueWarnings.length > 0
                            ? root.deploymentIssueWarnings.length + " "
                              + Language.text("项待确认")
                            : Language.text("检查通过")
                    tone: root.deploymentIssueBlockers.length > 0
                          ? "danger"
                          : root.deploymentIssueWarnings.length > 0
                            ? "warning" : "success"
                }
            }

            Label {
                Layout.fillWidth: true
                text: root.importSummaryText
                color: Theme.textSecondary
                font.family: Theme.fontFamilyMono
                font.pixelSize: Theme.fontCaption
                elide: Text.ElideMiddle
            }

            ScrollView {
                id: importPopupScroll
                objectName: "recipeDeploymentImportScroll"
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: availableWidth
                clip: true
                ScrollBar.vertical: FluentScrollBar { }

                ColumnLayout {
                    width: Math.max(0, importPopupScroll.availableWidth - 10)
                    spacing: 10

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: issueColumn.implicitHeight + 16
                        visible: root.deploymentIssueBlockers.length > 0
                                 || root.deploymentIssueWarnings.length > 0
                        radius: Theme.controlRadius
                        color: root.deploymentIssueBlockers.length > 0
                               ? Theme.dangerSoft : Theme.warningSoft
                        border.width: 1
                        border.color: root.deploymentIssueBlockers.length > 0
                                      ? Theme.danger : Theme.warning

                        ColumnLayout {
                            id: issueColumn
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            anchors.topMargin: 8
                            spacing: 3

                            Repeater {
                                model: root.deploymentIssueBlockers
                                delegate: Label {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    text: "• " + root.importIssueMessage(modelData)
                                    color: Theme.danger
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.Wrap
                                }
                            }
                            Repeater {
                                model: root.deploymentIssueWarnings
                                delegate: Label {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    text: "• " + root.importIssueMessage(modelData)
                                    color: Theme.warning
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.Wrap
                                }
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("运行依赖")
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                        }
                        Label {
                            text: Number(root.importInspection.runtimeRequirementPassedCount || 0)
                                  + " / "
                                  + root.importRuntimeRequirements.length
                            color: Theme.textMuted
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: root.importRuntimeRequirements.length === 0
                        text: Language.text("部署包未声明额外运行依赖；插件、相机、脚本与附件仍按内置基础项检查。")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.Wrap
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        visible: root.importRuntimeRequirements.length > 0
                        spacing: 5

                        Repeater {
                            model: root.importRuntimeRequirements
                            delegate: Rectangle {
                                id: runtimeRequirementRow
                                required property var modelData
                                required property int index

                                Layout.fillWidth: true
                                Layout.preferredHeight: runtimeRequirementLayout.implicitHeight + 14
                                radius: Theme.controlRadius
                                color: Theme.surface
                                border.width: 1
                                border.color: modelData.passed === true
                                              ? Theme.border
                                              : modelData.blocking === true
                                                ? Theme.danger : Theme.warning

                                RowLayout {
                                    id: runtimeRequirementLayout
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: 9
                                    anchors.rightMargin: 9
                                    spacing: 8

                                    FluentCheckBox {
                                        objectName: "recipeRuntimeRequirementConfirm-"
                                                    + runtimeRequirementRow.index
                                        visible: runtimeRequirementRow.modelData.confirmationRequired === true
                                                 || runtimeRequirementRow.modelData.confirmed === true
                                        checked: root.runtimeRequirementConfirmed(
                                                     runtimeRequirementRow.modelData.id)
                                        enabled: runtimeRequirementRow.modelData.confirmationRequired === true
                                                 || runtimeRequirementRow.modelData.confirmed === true
                                        text: Language.text("人工确认")
                                        onToggled: root.setRuntimeRequirementConfirmed(
                                                       runtimeRequirementRow.modelData.id,
                                                       checked)
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2

                                        Label {
                                            Layout.fillWidth: true
                                            text: String(runtimeRequirementRow.modelData.name
                                                         || runtimeRequirementRow.modelData.id
                                                         || "")
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            font.weight: Font.Medium
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: String(runtimeRequirementRow.modelData.kind || "")
                                                  + (String(runtimeRequirementRow.modelData.target
                                                            || "") !== ""
                                                     ? " · " + String(runtimeRequirementRow.modelData.target)
                                                     : "")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontMicro
                                            elide: Text.ElideMiddle
                                        }
                                        Label {
                                            objectName: "recipeRuntimeRequirementDescription-"
                                                        + runtimeRequirementRow.index
                                            Layout.fillWidth: true
                                            visible: text !== ""
                                            text: root.runtimeRequirementDescription(
                                                      runtimeRequirementRow.modelData)
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            wrapMode: Text.Wrap
                                        }
                                        Label {
                                            objectName: "recipeRuntimeRequirementExpected-"
                                                        + runtimeRequirementRow.index
                                            Layout.fillWidth: true
                                            visible: text !== ""
                                            text: root.runtimeRequirementExpectedText(
                                                      runtimeRequirementRow.modelData) === ""
                                                  ? ""
                                                  : Language.text("期望值") + " · "
                                                    + root.runtimeRequirementExpectedText(
                                                        runtimeRequirementRow.modelData)
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontMicro
                                            wrapMode: Text.WrapAnywhere
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: root.runtimeRequirementMessage(
                                                      runtimeRequirementRow.modelData)
                                            color: runtimeRequirementRow.modelData.blocking === true
                                                   ? Theme.danger : Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            wrapMode: Text.Wrap
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            visible: String(runtimeRequirementRow.modelData.actualSha256
                                                            || "") !== ""
                                            text: "SHA-256 · "
                                                  + String(runtimeRequirementRow.modelData.actualSha256
                                                           || "").substring(0, 16)
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontMicro
                                            elide: Text.ElideMiddle
                                        }
                                    }

                                    FluentTag {
                                        text: root.runtimeRequirementStatusText(
                                                  runtimeRequirementRow.modelData.status)
                                        tone: root.runtimeRequirementStatusTone(
                                                  runtimeRequirementRow.modelData.status)
                                    }
                                }
                            }
                        }
                    }

                    // 第 162 轮：运行依赖缺 OCR 语言包时，提供离线签名包入口。
                    RowLayout {
                        Layout.fillWidth: true
                        visible: root.hasOcrRuntimeRequirementAction
                                 && root.ocrPackManager !== null
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            text: root.ocrPackCanInstall
                                  ? Language.text("可由管理员离线安装已签名的语言包后重新核验")
                                  : Language.text("当前账号无权安装语言包")
                            color: root.ocrPackCanInstall ? Theme.textSecondary
                                                          : Theme.warning
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            wrapMode: Text.Wrap
                        }
                        FluentButton {
                            objectName: "recipeManageOcrPacksButton"
                            compact: true
                            kind: "secondary"
                            iconName: "settings"
                            label: Language.text("管理语言包…")
                            available: root.ocrPackCanInstall
                            onClicked: root.openOcrPackManager()
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: root.hasOcrRuntimeRequirementAction
                                 && root.ocrPackManager === null
                        text: Language.text("语言包管理器未就绪")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.Wrap
                    }

                    FluentInfoBar {
                        objectName: "recipeOcrPackPostInstallMessage"
                        Layout.fillWidth: true
                        visible: root.ocrPackPostInstallMessage !== ""
                        closable: false
                        severity: root.ocrPackPostInstallTone === "danger"
                                  ? "error"
                                  : root.ocrPackPostInstallTone === "success"
                                    ? "success" : "info"
                        message: root.ocrPackPostInstallMessage
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("现场绑定")
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                        }
                        Label {
                            visible: !root.bindingPreviewSupported
                            text: Language.text("凭据仅写入本机受保护配置")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontMicro
                        }
                        Label {
                            visible: root.bindingPreviewSupported
                            text: Language.text("凭据不会写入状态或摘要")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontMicro
                        }
                    }

                    // ---- 配置档选择器（仅新接口可用时显示）----
                    RowLayout {
                        id: bindingProfileRow
                        Layout.fillWidth: true
                        visible: root.bindingPreviewSupported
                        spacing: 8

                        FluentComboBox {
                            id: bindingProfileCombo
                            objectName: "recipeDeploymentBindingProfileCombo"
                            Layout.fillWidth: true
                            Layout.preferredHeight: 28
                            compact: true
                            model: root.bindingProfileOptions
                            textRole: "label"
                            currentIndex: root.selectedBindingProfileIndex
                            onActivated: function(index) {
                                var option = root.bindingProfileOptions[index]
                                root.selectBindingProfile(
                                            option ? String(option.id || "") : "")
                            }
                        }
                        FluentButton {
                            objectName: "recipeManageBindingProfilesButton"
                            compact: true
                            kind: "secondary"
                            iconName: "settings"
                            label: Language.text("管理配置档…")
                            visible: root.bindingProfileApiSupported
                            onClicked: deploymentBindingProfileDialog.openManagerWithPreferred(
                                           String(root.selectedBindingProfileId || ""))
                        }
                        FluentButton {
                            objectName: "recipeCreateBindingProfileButton"
                            compact: true
                            kind: "secondary"
                            iconName: "plus"
                            label: Language.text("从当前导入值创建")
                            visible: root.bindingPreviewRowCount > 0
                                     && root.bindingProfileApiSupported
                            onClicked: deploymentBindingProfileDialog.openForSeedWithPreferred(
                                            root.bindingSeedBindings(),
                                            Language.text("现场绑定配置档"),
                                            String(root.selectedBindingProfileId || ""))
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: root.bindingPreviewSupported
                                 && root.bindingProfileLoadError !== ""
                        text: root.bindingProfileLoadError
                        color: Theme.danger
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMicro
                        wrapMode: Text.Wrap
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: root.bindingPreviewSupported
                        text: root.bindingPreviewSummaryText()
                        color: Theme.textMuted
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontMicro
                        elide: Text.ElideRight
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: root.bindingPreviewSupported
                        text: Language.text("凭据只用于本次导入，不会写入磁盘")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMicro
                        wrapMode: Text.Wrap
                    }

                    // ---- 预览错误（包变化/配置档变化/not_ready）----
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: bindingPreviewErrorColumn.implicitHeight + 16
                        visible: root.bindingPreviewSupported
                                 && root.bindingPreviewError !== ""
                        radius: Theme.controlRadius
                        color: Theme.dangerSoft
                        border.width: 1
                        border.color: Theme.danger

                        ColumnLayout {
                            id: bindingPreviewErrorColumn
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            anchors.topMargin: 8
                            spacing: 4

                            Label {
                                Layout.fillWidth: true
                                text: root.bindingPreviewError
                                color: Theme.danger
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.Wrap
                            }
                            FluentButton {
                                objectName: "recipeRedoBindingPreviewButton"
                                compact: true
                                kind: "secondary"
                                iconName: "refresh"
                                label: Language.text("重新预览")
                                onClicked: {
                                    root.refreshBindingPreview()
                                    root.statusText = Language.text("预览已更新，请确认后导入")
                                }
                            }
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: !root.bindingPreviewSupported
                                 && importBindingModel.count === 0
                        text: Language.text("该部署包未声明需要现场填写的连接端点或凭据。")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.Wrap
                    }

                    ColumnLayout {
                        id: importBindingList
                        Layout.fillWidth: true
                        visible: !root.bindingPreviewSupported
                                 && importBindingModel.count > 0
                        spacing: 4

                        Repeater {
                            model: importBindingModel
                            delegate: RowLayout {
                                id: bindingRow
                                required property int index
                                required property string connectionName
                                required property string field
                                required property string value

                                Layout.fillWidth: true
                                Layout.preferredHeight: 30
                                spacing: 8

                                Label {
                                    Layout.preferredWidth: 112
                                    text: bindingRow.connectionName !== ""
                                          ? bindingRow.connectionName
                                          : Language.text("未命名连接")
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontCaption
                                    elide: Text.ElideRight
                                }
                                Label {
                                    Layout.preferredWidth: 88
                                    text: bindingRow.field
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontCaption
                                    elide: Text.ElideRight
                                }
                                FluentTextField {
                                    objectName: "recipeImportBindingField-"
                                                + bindingRow.index
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 28
                                    compact: true
                                    text: bindingRow.value
                                    placeholderText: Language.text("目标工位值")
                                    onTextEdited: root.setImportBindingValue(
                                                      bindingRow.index, text)
                                }
                            }
                        }
                    }

                    // ---- 新接口的绑定行（描述符驱动）----
                    Label {
                        Layout.fillWidth: true
                        visible: root.bindingPreviewSupported
                                 && root.bindingPreviewRowCount === 0
                        text: Language.text("该部署包未声明需要现场填写的连接端点或凭据。")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.Wrap
                    }

                    ColumnLayout {
                        id: bindingPreviewList
                        Layout.fillWidth: true
                        visible: root.bindingPreviewSupported
                                 && root.bindingPreviewRowCount > 0
                        spacing: 5

                        Repeater {
                            model: bindingPreviewModel
                            delegate: Rectangle {
                                id: previewRow
                                required property string rowKey
                                required property int index
                                readonly property var rowData: {
                                    const source =
                                        (root.bindingPreviewByKey || ({}))[rowKey]
                                    if (source)
                                        return source
                                    return {
                                        connectionName: "",
                                        type: "",
                                        providerId: "",
                                        field: "",
                                        descriptor: {},
                                        required: false,
                                        secret: false,
                                        site: false,
                                        status: "missing",
                                        source: "none",
                                        value: undefined,
                                        provided: false,
                                        masked: false,
                                        opaque: false,
                                        message: ""
                                    }
                                }

                                readonly property string rowType:
                                    root.bindingRowDescriptorType(
                                        previewRow.rowData.descriptor)
                                readonly property bool rowSecret:
                                    previewRow.rowData.secret === true
                                readonly property bool rowOpaque:
                                    previewRow.rowData.opaque === true
                                readonly property bool secretFilled:
                                    previewRow.rowSecret
                                    && root.secretBindingValue(
                                        previewRow.rowData.connectionName,
                                        previewRow.rowData.field) !== ""

                                Layout.fillWidth: true
                                Layout.preferredHeight:
                                        previewRowLayout.implicitHeight + 14
                                radius: Theme.controlRadius
                                color: Theme.surface
                                border.width: 1
                                border.color: previewRow.rowData.status === "conflict"
                                              ? Theme.danger
                                              : previewRow.rowData.status === "missing"
                                                ? Theme.warning : Theme.border

                                ColumnLayout {
                                    id: previewRowLayout
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.leftMargin: 9
                                    anchors.rightMargin: 9
                                    anchors.topMargin: 7
                                    spacing: 4

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Label {
                                            Layout.preferredWidth: 118
                                            text: previewRow.rowData.connectionName !== ""
                                                  ? previewRow.rowData.connectionName
                                                  : Language.text("未命名连接")
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontCaption
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.preferredWidth: 86
                                            text: String(previewRow.rowData.type || "")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontMicro
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.preferredWidth: 92
                                            text: String(previewRow.rowData.providerId || "")
                                            visible: previewRow.rowData.providerId !== ""
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontMicro
                                            elide: Text.ElideMiddle
                                        }
                                        FluentTag {
                                            text: root.bindingRowStatusText(
                                                      previewRow.rowData.status)
                                            tone: root.bindingRowStatusTone(
                                                      previewRow.rowData.status)
                                        }
                                        FluentTag {
                                            text: root.bindingRowSourceText(
                                                      previewRow.rowData.source)
                                            tone: "neutral"
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: previewRow.rowData.required === true
                                                  ? Language.text("必填")
                                                  : Language.text("可选")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            horizontalAlignment: Text.AlignRight
                                            elide: Text.ElideRight
                                        }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        Label {
                                            Layout.preferredWidth: 132
                                            text: root.bindingRowLabel(previewRow.rowData)
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.preferredWidth: 92
                                            text: String(previewRow.rowData.field || "")
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontMicro
                                            elide: Text.ElideRight
                                        }

                                        BindingPreviewEditor {
                                            objectName: "recipeDeploymentBindingEditor-"
                                                        + previewRow.index
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 28
                                            rowType: previewRow.rowType
                                            descriptor: previewRow.rowData.descriptor
                                            secret: previewRow.rowSecret
                                            opaque: previewRow.rowOpaque
                                            value: previewRow.rowSecret
                                                   ? root.secretBindingValue(
                                                         previewRow.rowData.connectionName,
                                                         previewRow.rowData.field)
                                                   : root.bindingRowCurrentValue(
                                                         previewRow.rowData)
                                            onValueEdited: function(newValue) {
                                                if (previewRow.rowSecret) {
                                                    root.setSecretBindingValue(
                                                        previewRow.rowData.connectionName,
                                                        previewRow.rowData.field,
                                                        newValue)
                                                } else {
                                                    root.setManualBindingValue(
                                                        previewRow.rowData.connectionName,
                                                        previewRow.rowData.field,
                                                        newValue)
                                                }
                                                root.scheduleBindingPreviewRefresh()
                                            }
                                        }

                                        Label {
                                            Layout.preferredWidth: 84
                                            visible: previewRow.rowSecret
                                            text: previewRow.secretFilled
                                                  ? Language.text("已填写")
                                                  : Language.text("未填写")
                                            color: previewRow.secretFilled
                                                   ? Theme.success : Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            horizontalAlignment: Text.AlignRight
                                            elide: Text.ElideRight
                                        }
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        visible: previewRow.rowSecret
                                        text: Language.text("仅本次导入使用")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMicro
                                        wrapMode: Text.Wrap
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        visible: previewRow.rowOpaque
                                        text: Language.text("该字段未在当前连接描述符中声明，配置按 opaque 保留且不会应用")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMicro
                                        wrapMode: Text.Wrap
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        visible: !previewRow.rowOpaque
                                                 && previewRow.rowData.message !== ""
                                        text: root.bindingIssueMessage(
                                                  { message: previewRow.rowData.message })
                                        color: previewRow.rowData.status === "conflict"
                                               ? Theme.danger : Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMicro
                                        wrapMode: Text.Wrap
                                    }
                                }
                            }
                        }
                    }

                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Label {
                    Layout.fillWidth: true
                    text: root.importAllowed
                          ? Language.text("导入后生成草稿配方，不会自动发布或覆盖现有配方。")
                          : Language.text("请先解决阻塞项后再导入。")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.Wrap
                }
                ActionButton {
                    label: Language.text("取消")
                    onClicked: deploymentImportPopup.close()
                }
                ActionButton {
                    objectName: "recipeConfirmDeploymentImportButton"
                    label: Language.text("导入为草稿")
                    iconName: "check"
                    primary: true
                    enabledButton: root.importAllowed
                    onClicked: root.confirmDeploymentImport()
                }
            }
        }
    }

    // 声明在导入弹窗之后，确保从运行依赖区打开时显示在最上层。
    OcrLanguagePackDialog {
        id: ocrLanguagePackDialog
        manager: root.ocrPackManager
        canInstall: root.ocrPackCanInstall
        canConfigure: root.ocrPackCanConfigure
        autoOpen: false
        onPackInstalled: function(activeRevision) {
            root.refreshAfterOcrPackInstall(activeRevision)
        }
    }

    Popup {
        id: rollbackConfirm
        objectName: "recipeRollbackConfirmPopup"
        anchors.centerIn: Overlay.overlay
        width: 430
        modal: true
        closePolicy: Popup.CloseOnEscape
        padding: 20

        FluentPopupTransition {
            id: rollbackPopupTransition
            target: rollbackConfirm
            riseDistance: 12
        }
        enter: rollbackPopupTransition.enterTransition
        exit: rollbackPopupTransition.exitTransition

        background: Rectangle {
            color: Theme.panel
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }

        contentItem: ColumnLayout {
            spacing: 12

            Label {
                Layout.fillWidth: true
                text: Language.text("回滚到历史版本？")
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.weight: Font.DemiBold
            }
            Label {
                Layout.fillWidth: true
                text: Language.text("将基于 v") + root.pendingRollbackVersion
                      + Language.text(" 生成新的不可变发布版本，历史记录不会被删除。")
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                wrapMode: Text.Wrap
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                ActionButton {
                    label: Language.text("取消")
                    onClicked: {
                        root.pendingRollbackVersion = 0
                        rollbackConfirm.close()
                    }
                }
                ActionButton {
                    objectName: "recipeConfirmRollbackButton"
                    label: Language.text("确认回滚")
                    iconName: "history"
                    primary: true
                    onClicked: root.confirmRollback()
                }
            }
        }
    }

    Popup {
        id: restoreConfirm
        objectName: "recipeRestoreConfirmPopup"
        anchors.centerIn: Overlay.overlay
        width: 450
        modal: true
        closePolicy: Popup.CloseOnEscape
        padding: 20

        FluentPopupTransition {
            id: restorePopupTransition
            target: restoreConfirm
            riseDistance: 12
        }
        enter: restorePopupTransition.enterTransition
        exit: restorePopupTransition.exitTransition

        background: Rectangle {
            color: Theme.panel
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
        }

        contentItem: ColumnLayout {
            spacing: 12

            Label {
                Layout.fillWidth: true
                text: Language.text("恢复工位配置？")
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.weight: Font.DemiBold
            }
            Label {
                Layout.fillWidth: true
                text: Language.text("将用备份替换本机配方、发布历史、标定和现场绑定：")
                      + "\n" + root.baseName(root.pendingRestorePath)
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            }
            Label {
                Layout.fillWidth: true
                text: Language.text("恢复前会校验备份完整性；校验失败不会修改当前配置。")
                color: Theme.warning
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                wrapMode: Text.Wrap
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                ActionButton {
                    label: Language.text("取消")
                    onClicked: {
                        root.pendingRestorePath = ""
                        restoreConfirm.close()
                    }
                }
                ActionButton {
                    objectName: "recipeConfirmRestoreButton"
                    label: Language.text("确认恢复")
                    iconName: "check"
                    danger: true
                    onClicked: root.confirmRestoreInstallation()
                }
            }
        }
    }

    Popup {
        id: diffPopup

        // 统一浮层过渡：淡入 + 上浮 + 轻微放大
        FluentPopupTransition {
            id: popupTransition
            target: diffPopup
            riseDistance: 12
        }
        enter: popupTransition.enterTransition
        exit: popupTransition.exitTransition
        anchors.centerIn: Overlay.overlay
        width: 600
        modal: true
        closePolicy: Popup.CloseOnEscape
        padding: 20

        background: Rectangle {
            color: Theme.panel
            radius: Theme.dialogRadius
            border.width: 1
            border.color: Theme.borderStrong
            // Fluent elevation：模态弹窗用 overlay 级投影，与背景分层
            FluentElevation {
                level: "overlay"
                target: diffPopup
            }
        }

        contentItem: ColumnLayout {
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Label {
                    Layout.fillWidth: true
                    text: Language.text("配置对比")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
            }
            Label {
                Layout.fillWidth: true
                text: Language.text("左列为配方相对当前配置的变化；应用后除“相同”外都会被覆盖。")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                lineHeight: Theme.lineHeightBody
                lineHeightMode: Text.FixedHeight
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            }

            Repeater {
                model: root.diffRows
                delegate: Rectangle {
                    id: diffRow
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.preferredHeight: 42
                    radius: Theme.controlRadius
                    color: Theme.surface
                    border.width: 1
                    border.color: Theme.border

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 10

                        Label {
                            Layout.preferredWidth: 96
                            text: root.sectionLabel(diffRow.modelData.key)
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontBody
                            font.weight: Font.Medium
                        }
                        Label {
                            Layout.preferredWidth: 46
                            text: root.statusLabel(diffRow.modelData.status)
                            color: root.statusColor(diffRow.modelData.status)
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                        }
                        Label {
                            Layout.fillWidth: true
                            text: diffRow.modelData.detail || ""
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                FluentButton {
                    label: Language.text("关闭")
                    onClicked: diffPopup.close()
                }
            }
        }
    }

    Popup {
        id: deleteConfirm

        enter: Transition {
            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.motionFast
                              easing.type: Theme.easingEnter }
        }
        anchors.centerIn: Overlay.overlay
        width: 390
        modal: true
        closePolicy: Popup.CloseOnEscape
        padding: 20

        contentItem: ColumnLayout {
            spacing: 12
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Label {
                    Layout.fillWidth: true
                    text: Language.text("确定删除当前配方？")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontTitle
                    font.weight: Font.DemiBold
                }
            }
            Label {
                Layout.fillWidth: true
                text: Language.text("只会删除配方文件，不会修改当前正在运行的设备配置。")
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                wrapMode: Text.Wrap
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                ActionButton {
                    label: Language.text("取消")
                    onClicked: deleteConfirm.close()
                }
                ActionButton {
                    label: Language.text("删除")
                    danger: true
                    onClicked: {
                        deleteConfirm.close()
                        root.deleteSelectedRecipe()
                    }
                }
            }
        }
        background: Rectangle {
            color: Theme.panel
            radius: Theme.dialogRadius
            border.color: Theme.borderStrong
            border.width: 1
            // Fluent elevation：模态弹窗用 overlay 级投影，与背景分层
            FluentElevation {
                level: "overlay"
                target: deleteConfirm
            }
        }
    }
}
