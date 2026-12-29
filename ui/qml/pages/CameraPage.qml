import QtQuick
import com.lcy.language
import com.lcy.theme
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.core
import com.lcy.authManager
import "../components"
import "../dialogs"
import "../logic/CameraParameters.js" as CameraParameters
pragma ComponentBehavior: Bound

Item {
    id: root

    property var cameraMgr: null
    property var recipeMgr: null
    property bool executionActive: false
    property string selectedCamera: ""
    property string selectedProviderId: ""
    property string selectedRecipeId: ""
    property string pendingDeleteRecipeId: ""
    property string pendingDeleteRecipeName: ""
    property var pendingMigrationPlan: ({})
    property var pendingMigrationRecipe: ({})
    property string parameterError: ""
    property string schemaNotice: ""
    property string statusText: Language.text("调整参数并应用，或采集当前画面")
    property int previewRevision: 0
    property int cameraRevision: 0
    property var selectedCameraInfo: ({})
    property var parameterSchema: ({})
    property string schemaSource: ""
    property string schemaId: ""
    property int schemaVersion: 0
    property string schemaFingerprint: ""
    // 相机当前期望配置（含未知/厂商参数），是表单/预设载入的原始基线。
    property var workingParameters: ({})
    property bool parameterBaselineReady: false
    property int parameterResetRevision: 0
    property var backendFieldErrors: ({})
    property int pendingParameterCount: 0
    property string recipeCompatibilityKey: ""
    property string toastMessage: ""
    property bool toastVisible: false
    // Set while an asynchronous camera request is in flight so the header can
    // show a progress ring and the buttons cannot queue duplicate requests.
    property bool cameraBusy: false
    property real activeApplyRequestId: 0
    property string activeApplyCamera: ""
    // 连续预览：由相机线程按帧率取帧，经 ImageProvider 直接显示，不落盘
    property bool continuousPreview: false
    property int previewSequence: 0
    property bool previewActive: false
    property string previewingCamera: ""

    property bool previewFrozen: false
    // 预览查看器：100% 表示整图适应预览区，放大/平移只改变显示变换。
    property real previewZoom: 1.0
    property real previewOffsetX: 0.0
    property real previewOffsetY: 0.0

    readonly property bool selectedCameraConnected: selectedCameraInfo.connected === true
    readonly property bool hasPendingParameterChanges: pendingParameterCount > 0
    readonly property string activeParameterError: parameterError !== ""
        ? parameterError
        : (parameterForm ? parameterForm.errorSummary : "")
    readonly property real previewMinZoom: 0.5
    readonly property real previewMaxZoom: 5.0
    readonly property int previewZoomPercent: Math.round(previewZoom * 100)
    readonly property real previewDecodeScale: Math.max(0.5, Math.min(3.0, previewZoom))
    readonly property string previewUrl: previewSource()
    readonly property string previewState: {
        if (previewImage.status === Image.Error)
            return "error"
        if (previewUrl === "")
            return "empty"
        if (continuousPreview)
            return previewSequence > 0 ? "live" : "loading"
        if (previewFrozen)
            return "frozen"
        if (previewImage.status === Image.Loading)
            return "loading"
        return "captured"
    }
    readonly property string previewStateText: {
        switch (previewState) {
        case "error": return Language.text("图像加载失败")
        case "empty": return Language.text("暂无预览")
        case "live": return Language.text("实时")
        case "loading": return Language.text("加载中")
        case "frozen": return Language.text("已冻结")
        default: return Language.text("已采集")
        }
    }
    readonly property string previewStateShape: {
        switch (previewState) {
        case "error": return "fault"
        case "live": return "run"
        case "loading": return "busy"
        case "frozen": return "stop"
        case "empty": return "offline"
        default: return "idle"
        }
    }
    readonly property color previewStateColor: {
        switch (previewState) {
        case "error": return Theme.danger
        case "live": return Theme.success
        case "frozen": return Theme.warning
        case "loading": return Theme.accent
        case "empty": return Theme.textMuted
        default: return Theme.accent
        }
    }
    readonly property color previewStateBackground: {
        switch (previewState) {
        case "error": return Theme.dangerSoft
        case "live": return Theme.successSoft
        case "frozen": return Theme.warningSoft
        case "loading": return Theme.accentSoft
        default: return Theme.surfaceRaised
        }
    }

    Connections {
        target: root.cameraMgr

        function onCameraStateChanged(name) {
            root.cameraRevision += 1
            if (name === root.selectedCamera) {
                root.refreshSelectedCamera(false)
                if (!root.selectedCameraConnected) {
                    root.continuousPreview = false
                    root.previewFrozen = false
                }
                root.syncPreview()
            }
        }

        function onPreviewFrameReady(name, sequence) {
            // 预览定时器属于当前发起预览的页面；其它页面共用同一个 Provider 时，
            // 隐藏页不能因为收到帧就把自己误标记为“已启动”。
            if (!root.previewActive || name !== root.selectedCamera)
                return
            root.previewSequence = Number(sequence)
        }

        function onPreviewFailed(name, error) {
            if (!root.previewActive || name !== root.selectedCamera)
                return
            root.previewActive = false
            root.previewingCamera = ""
            root.continuousPreview = false
            root.statusText = error !== "" ? error : Language.text("连续预览已停止")
        }

        function onCameraCaptureFinished(name, imagePath, error) {
            root.cameraBusy = false   // 先解锁，避免在途切换相机后 busy 卡死至看门狗
            if (name !== root.selectedCamera)
                return
            if (error !== "") {
                root.statusText = error
                return
            }
            root.previewRevision += 1
            root.refreshSelectedCamera(false)
            root.statusText = ""
        }

        function onCameraOperationFinished(name, operation, result) {
            if (operation === "applyParameters") {
                if (!root.applyResultMatchesActiveRequest(name, result))
                    return
                root.cameraBusy = false
                root.activeApplyRequestId = 0
                root.activeApplyCamera = ""
            }
            if (result && result.stale === true) {
                // 旧请求的结果不能解锁/覆盖当前在途的新请求。
                if (operation !== "applyParameters"
                        && name !== root.selectedCamera) {
                    root.cameraBusy = false
                }
                return
            }
            if (operation !== "applyParameters")
                root.cameraBusy = false
            if (name !== root.selectedCamera)
                return
            if (!result.ok) {
                root.statusText = result.error || root.cameraMgr.lastError
                if (operation === "applyParameters") {
                    root.parameterError = root.statusText
                    root.backendFieldErrors = result.fieldErrors || ({})
                }
                Logger.logError("相机操作失败：" + root.statusText)
                return
            }
            if (operation === "applyParameters") {
                root.statusText = ""
                root.parameterError = ""
                root.backendFieldErrors = ({})
                root.previewRevision += 1
                root.refreshSelectedCamera(false)
                root.loadParameterBaselineFromInfo(root.selectedCameraInfo)
                root.showToast(Language.text("参数已应用") + " · "
                               + Qt.formatTime(new Date(), "HH:mm"))
            } else if (operation === "connect") {
                root.statusText = ""
                root.previewRevision += 1
            } else if (operation === "disconnect") {
                root.statusText = ""
            }
            root.refreshSelectedCamera(false)
        }
    }

    ListModel { id: cameraModel }
    ListModel { id: recipeModel }

    // 完成信号丢失时兜底解除 busy；超时必须大于用户配置的相机超时，
    // 否则长超时采集会在请求仍在途时被提前解锁，导致采集请求重叠。
    Timer {
        interval: {
            parameterForm ? parameterForm.draftRevision : 0
            var timeout = root.numberValue(
                        root.valueForKey("timeoutMs", 1000), 1000)
            return Math.max(15000, 2 * timeout + 5000)
        }
        running: root.cameraBusy
        onTriggered: {
            root.cameraBusy = false
            root.activeApplyRequestId = 0
            root.activeApplyCamera = ""
        }
    }

    Timer {
        id: toastTimer
        interval: 2400
        onTriggered: root.toastVisible = false
    }

    function numberValue(text, fallback) {
        return CameraParameters.numberValue(text, fallback)
    }

    function applyResultMatchesActiveRequest(name, result) {
        if (activeApplyCamera !== "" && name !== activeApplyCamera)
            return false
        var finishedId = Number(result && result.requestId !== undefined
                                ? result.requestId : 0)
        if (finishedId > 0 && activeApplyRequestId > 0
                && finishedId !== activeApplyRequestId) {
            return false
        }
        return true
    }

    function cameraInfo(name) {
        var revision = cameraRevision
        if (!cameraMgr || typeof cameraMgr.cameraInfo !== "function")
            return ({})
        return cameraMgr.cameraInfo(name) || ({})
    }

    function resolveParameterSchema(info, values) {
        return CameraParameters.resolveSchema(info || ({}), values || ({}))
    }

    function loadParameterBaselineFromInfo(info) {
        info = info || ({})
        var raw = info.parameters && typeof info.parameters === "object"
                ? info.parameters : ({})
        parameterSchema = resolveParameterSchema(info, raw)
        workingParameters = CameraParameters.cloneValue(raw)
        schemaSource = String(info.schemaSource || "")
        schemaId = String(info.schemaId || parameterSchema.id || "")
        schemaVersion = Number(info.schemaVersion
                               || parameterSchema.schemaVersion || 0)
        schemaFingerprint = String(info.schemaFingerprint
                                   || parameterSchema.schemaFingerprint || "")
        parameterBaselineReady = true
        parameterError = ""
        schemaNotice = ""
        backendFieldErrors = ({})
        pendingParameterCount = 0
        parameterResetRevision += 1
    }

    function refreshSelectedCamera(updateFields) {
        if (!cameraMgr || selectedCamera === "")
            return
        var info = cameraInfo(selectedCamera)
        selectedCameraInfo = info
        selectedProviderId = info.providerId || ""
        if (updateFields) {
            loadParameterBaselineFromInfo(info)
            statusText = info.available
                    ? Language.text("调整参数并应用，或采集当前画面")
                    : Language.text("相机不可用")
        } else {
            var nextRaw = info.parameters && typeof info.parameters === "object"
                    ? info.parameters : ({})
            var nextSchema = resolveParameterSchema(info, nextRaw)
            var nextFingerprint = String(info.schemaFingerprint
                    || nextSchema.schemaFingerprint || "")
            if (nextFingerprint !== ""
                    && nextFingerprint !== schemaFingerprint) {
                if (!hasPendingParameterChanges) {
                    loadParameterBaselineFromInfo(info)
                } else {
                    parameterSchema = nextSchema
                    workingParameters = CameraParameters.cloneValue(nextRaw)
                    schemaId = String(info.schemaId
                                      || nextSchema.id || "")
                    schemaVersion = Number(info.schemaVersion
                                           || nextSchema.schemaVersion || 0)
                    schemaFingerprint = nextFingerprint
                    schemaSource = String(info.schemaSource
                                          || (nextSchema.inferred
                                              ? "inferred" : ""))
                    schemaNotice = Language.text(
                                "相机 schema 已更新，当前草稿已保留；放弃可恢复新基线")
                    parameterError = ""
                    backendFieldErrors = ({})
                }
            }
        }
        if (recipeCompatibilityKeyFor(selectedCameraInfo)
                !== recipeCompatibilityKey) {
            reloadRecipes()
        }
    }

    function reloadCameras() {
        var previous = selectedCamera
        cameraModel.clear()
        if (!cameraMgr)
            return
        var names = cameraMgr.cameraNames()
        for (var i = 0; i < names.length; ++i)
            cameraModel.append({ cameraName: names[i] })
        if (previous !== "" && names.indexOf(previous) >= 0)
            selectedCamera = previous
        else {
            selectedCamera = names.length > 0 ? names[0] : ""
            selectedCameraInfo = ({})
        }
        if (selectedCamera !== "")
            selectCamera(selectedCamera)
    }

    function recipeCompatibilityKeyFor(info) {
        if (!info)
            return selectedCamera
        return [selectedCamera,
                info.providerId || "",
                info.deviceId || "",
                info.schemaId || "",
                String(info.schemaVersion || 0),
                info.schemaFingerprint || ""].join("|")
    }

    function recipeCompatibility(recipe) {
        if (!recipe)
            return { status: "unknownIdentity", compatible: false,
                     reason: Language.text("预设内容无效") }
        if (selectedCamera === "")
            return { status: "noCamera", compatible: false,
                     reason: Language.text("请先选择相机") }
        if (recipeMgr && typeof recipeMgr.compatibility === "function") {
            var result = recipeMgr.compatibility(recipe, selectedCameraInfo)
            if (result && result.status) {
                return {
                    status: String(result.status),
                    compatible: result.compatible === true,
                    reason: result.reason ? Language.text(String(result.reason)) : ""
                }
            }
        }
        if (recipe.providerId && selectedCameraInfo.providerId
                && String(recipe.providerId) !== String(selectedCameraInfo.providerId)) {
            return { status: "differentProvider", compatible: false,
                     reason: Language.text("预设属于其他相机插件") }
        }
        if (recipe.deviceId && selectedCameraInfo.deviceId
                && String(recipe.deviceId) !== String(selectedCameraInfo.deviceId)) {
            return { status: "sameProviderDifferentDevice", compatible: false,
                     reason: Language.text("相机插件相同，但设备身份不同") }
        }
        if (recipe.schemaFingerprint && selectedCameraInfo.schemaFingerprint
                && String(recipe.schemaFingerprint)
                   !== String(selectedCameraInfo.schemaFingerprint)) {
            return { status: "schemaChanged", compatible: false,
                     reason: Language.text("设备 schema 已变化，需要确认兼容项") }
        }
        return { status: "exact", compatible: true, reason: "" }
    }

    function compatibilityLabel(status) {
        switch (status) {
        case "exact": return Language.text("兼容")
        case "sameProviderDifferentDevice": return Language.text("设备不同")
        case "schemaChanged": return Language.text("Schema 已变化")
        case "differentProvider": return Language.text("插件不同")
        case "noCamera": return Language.text("未选择相机")
        default: return Language.text("身份未知")
        }
    }

    function compatibilityTone(status) {
        switch (status) {
        case "exact": return "success"
        case "differentProvider": return "danger"
        case "unknownIdentity": return "neutral"
        default: return "warning"
        }
    }

    function reloadRecipes() {
        recipeModel.clear()
        recipeCompatibilityKey = recipeCompatibilityKeyFor(selectedCameraInfo)
        if (!recipeMgr)
            return
        var recipes = recipeMgr.recipes || []
        for (var i = 0; i < recipes.length; ++i) {
            var recipe = recipes[i]
            var compat = recipeCompatibility(recipe)
            recipeModel.append({
                recipeId: recipe.id || "",
                recipeName: recipe.name || "",
                cameraName: recipe.cameraName || "",
                providerId: recipe.providerId || "",
                deviceId: recipe.deviceId || "",
                schemaId: recipe.schemaId || "",
                schemaVersion: Number(recipe.schemaVersion || 0),
                schemaFingerprint: recipe.schemaFingerprint || "",
                updatedAt: recipe.updatedAt || "",
                compatible: compat.compatible === true,
                compatStatus: compat.status,
                compatText: compatibilityLabel(compat.status),
                compatTone: compatibilityTone(compat.status),
                compatReason: compat.reason || ""
            })
        }
    }

    function selectCamera(name) {
        if (!cameraMgr || name === "")
            return
        selectedCamera = name
        parameterError = ""
        schemaNotice = ""
        backendFieldErrors = ({})
        refreshSelectedCamera(true)
        previewRevision += 1
    }

    function valueForKey(key, fallback) {
        var values = parameterForm ? parameterForm.mergedValues()
                                   : workingParameters
        if (values && typeof values === "object"
                && Object.prototype.hasOwnProperty.call(values, key)) {
            var value = values[key]
            if (value !== undefined && value !== null && value !== "")
                return value
        }
        return fallback
    }

    function updatePendingCount() {
        pendingParameterCount = parameterForm ? parameterForm.dirtyCount : 0
    }

    function parameterIssues(values) {
        var candidate = values === undefined ? currentParameters() : values
        return CameraParameters.validateParameters(
                    parameterSchema, candidate, Language.text,
                    workingParameters || ({}))
    }

    function parameterValues() {
        return currentParameters()
    }

    function currentParameters() {
        if (parameterForm)
            return parameterForm.mergedValues()
        return CameraParameters.cloneValue(workingParameters || ({}))
    }

    function setParameterValues(values) {
        if (!parameterForm || !values || typeof values !== "object")
            return false
        var keys = Object.keys(values)
        for (var i = 0; i < keys.length; ++i)
            parameterForm.setDraftValue(keys[i], values[keys[i]])
        updatePendingCount()
        return true
    }

    // 测试/手工导入兼容入口：按 schema 类型解析文本值。
    function setParameterTexts(values) {
        if (!parameterForm || !values || typeof values !== "object")
            return false
        var keys = Object.keys(values)
        for (var i = 0; i < keys.length; ++i) {
            var key = keys[i]
            var field = CameraParameters.parameterByKey(parameterSchema, key)
            var raw = values[key]
            var value = raw
            if (field && (field.type === "number" || field.type === "integer")) {
                value = CameraParameters.parseFieldText(field, raw)
            } else if (field && field.type === "boolean"
                       && typeof raw === "string") {
                var text = String(raw).trim().toLowerCase()
                value = text === "true" ? true : text === "false" ? false : raw
            } else if (field && field.type === "string") {
                value = String(raw === undefined || raw === null ? "" : raw)
            }
            parameterForm.setDraftValue(key, value)
        }
        updatePendingCount()
        return true
    }

    function revertParameters() {
        parameterResetRevision += 1
        parameterError = ""
        schemaNotice = ""
        backendFieldErrors = ({})
        pendingParameterCount = 0
        statusText = Language.text("已放弃未应用的参数修改")
    }

    function showToast(message) {
        toastMessage = message
        toastVisible = true
        toastTimer.restart()
    }

    function applyParameters() {
        if (!cameraMgr || selectedCamera === "") {
            statusText = Language.text("请先选择相机")
            return false
        }
        var candidate = currentParameters()
        var issues = parameterIssues(candidate)
        if (issues.length > 0) {
            parameterError = issues.slice(0, 3).join("；")
            return false
        }
        parameterError = ""
        backendFieldErrors = ({})
        cameraBusy = true
        activeApplyCamera = selectedCamera
        activeApplyRequestId = 0
        var patch = parameterForm ? parameterForm.patch() : candidate
        var requestId = cameraMgr.applyCameraParametersAsync(selectedCamera, patch)
        if (cameraBusy && activeApplyCamera === selectedCamera
                && activeApplyRequestId <= 0) {
            activeApplyRequestId = Number(requestId || 0)
        }
        statusText = Language.text("正在应用参数")
        return true
    }

    function reloadPlugins() {
        if (!cameraMgr || executionActive)
            return
        if (!AuthManager.authenticated || !AuthManager.can("camera.configure")) {
            statusText = Language.text("当前用户无权管理插件")
            return
        }
        var ok = cameraMgr.reloadCameraPlugins()
        reloadCameras()
        reloadRecipes()
        statusText = ok ? Language.text("插件已热重载")
                        : (cameraMgr.lastError || Language.text("插件热重载失败"))
    }

    function capturePreview() {
        if (!cameraMgr || selectedCamera === "") {
            statusText = Language.text("请先选择相机")
            return
        }
        cameraBusy = true
        previewFrozen = false
        cameraMgr.captureCamera(selectedCamera)
        statusText = Language.text("正在采集")
    }

    function previewInterval() {
        // 预览限速约 15fps：5MP 相机全帧拷贝/绘制开销较大
        var frameRate = numberValue(valueForKey("frameRate", 30), 30)
        return Math.max(66, Math.round(1000 / Math.max(1, frameRate)))
    }

    function stopActivePreview() {
        if (previewActive && cameraMgr && previewingCamera !== "")
            cameraMgr.stopPreview(previewingCamera)
        previewActive = false
        previewingCamera = ""
    }

    function syncPreview() {
        var shouldRun = continuousPreview && visible && selectedCameraConnected
                && selectedCamera !== "" && !cameraBusy
        if (previewActive && previewingCamera !== selectedCamera)
            stopActivePreview()
        if (shouldRun && !previewActive) {
            cameraMgr.startPreview(selectedCamera, previewInterval())
            previewActive = true
            previewingCamera = selectedCamera
        } else if (!shouldRun && previewActive) {
            stopActivePreview()
        }
    }

    function restartPreviewInterval() {
        if (!previewActive)
            return
        stopActivePreview()
        syncPreview()
    }

    onContinuousPreviewChanged: {
        if (continuousPreview)
            previewFrozen = false
        else if (previewSequence > 0)
            previewFrozen = true
        syncPreview()
    }
    onCameraBusyChanged: syncPreview()
    onSelectedCameraChanged: {
        previewSequence = 0
        stopActivePreview()
        previewFrozen = false
        resetPreviewView()
        syncPreview()
    }
    onVisibleChanged: {
        if (visible)
            syncPreview()
        else
            stopActivePreview()
    }
    Component.onDestruction: stopActivePreview()

    function previewSource() {
        if ((continuousPreview || previewFrozen) && previewSequence > 0
                && selectedCamera !== "") {
            return "image://camera-preview/" + encodeURIComponent(selectedCamera)
                    + "?v=" + previewSequence
        }
        if (!selectedCameraInfo || !selectedCameraInfo.imagePath)
            return ""
        return "file://" + encodeURI(selectedCameraInfo.imagePath) + "?v=" + previewRevision
    }

    function clampPreviewZoom(value) {
        return Math.max(previewMinZoom, Math.min(previewMaxZoom,
                                                Number(value) || 1.0))
    }

    function resetPreviewView() {
        previewZoom = 1.0
        previewOffsetX = 0.0
        previewOffsetY = 0.0
    }

    function zoomPreviewTo(value, anchorX, anchorY) {
        const target = clampPreviewZoom(value)
        const previous = previewZoom
        if (Math.abs(target - previous) < 0.001)
            return
        if (target <= 1.001) {
            previewZoom = target
            previewOffsetX = 0.0
            previewOffsetY = 0.0
            return
        }
        const ax = anchorX === undefined ? previewViewport.width / 2 : Number(anchorX)
        const ay = anchorY === undefined ? previewViewport.height / 2 : Number(anchorY)
        const ratio = target / previous
        previewOffsetX = ax - (ax - previewOffsetX) * ratio
        previewOffsetY = ay - (ay - previewOffsetY) * ratio
        previewZoom = target
    }

    function zoomPreviewBy(factor, anchorX, anchorY) {
        zoomPreviewTo(previewZoom * Number(factor), anchorX, anchorY)
    }

    function newRecipe() {
        selectedRecipeId = ""
        recipeNameField.text = ""
        statusText = Language.text("正在新建相机参数预设")
    }

    function saveCurrentRecipe() {
        if (!recipeMgr || selectedCamera === "") {
            statusText = Language.text("请先选择相机")
            return ""
        }
        var parameters = currentParameters()
        var issues = parameterIssues(parameters)
        if (issues.length > 0) {
            parameterError = issues.slice(0, 3).join("；")
            statusText = Language.text("参数无效，无法保存预设")
            return ""
        }
        var info = cameraInfo(selectedCamera)
        var payload = {
            cameraName: selectedCamera,
            providerId: info.providerId || "",
            deviceId: info.deviceId || "",
            schemaId: info.schemaId || schemaId,
            schemaVersion: Number(info.schemaVersion || schemaVersion || 0),
            schemaFingerprint: info.schemaFingerprint || schemaFingerprint,
            parameters: parameters
        }
        var id = recipeMgr.saveRecipe(selectedRecipeId, recipeNameField.text, payload)
        if (id === "") {
            statusText = recipeMgr.lastError
            return ""
        }
        selectedRecipeId = id
        statusText = Language.text("相机参数预设已保存")
        reloadRecipes()
        return id
    }

    function applyRecipeParameters(recipe) {
        parameterResetRevision += 1
        parameterError = ""
        backendFieldErrors = ({})
        var parameters = recipe && recipe.parameters ? recipe.parameters : ({})
        var keys = Object.keys(parameters)
        for (var i = 0; i < keys.length; ++i)
            parameterForm.setDraftValue(
                        keys[i], CameraParameters.cloneValue(parameters[keys[i]]))
        updatePendingCount()
    }

    function loadRecipe(recipeId) {
        if (!recipeMgr)
            return false
        if (selectedCamera === "") {
            statusText = Language.text("请先选择相机")
            return false
        }
        var recipe = recipeMgr.loadRecipe(recipeId)
        if (!recipe || !recipe.parameters) {
            statusText = recipeMgr.lastError || Language.text("相机参数预设内容无效")
            return false
        }
        var compat = recipeCompatibility(recipe)
        if (compat.compatible !== true) {
            statusText = Language.text("预设与当前相机不兼容：")
                    + (compat.reason || compatibilityLabel(compat.status))
                    + "；" + Language.text("请使用迁移兼容项")
            return false
        }
        selectedRecipeId = recipeId
        recipeNameField.text = recipe.name || ""
        applyRecipeParameters(recipe)
        statusText = Language.text("相机参数预设已载入，点击应用参数")
        return true
    }

    function migrateRecipe(recipeId) {
        if (!recipeMgr) {
            statusText = Language.text("相机参数预设管理器不可用")
            return false
        }
        if (selectedCamera === "") {
            statusText = Language.text("请先选择相机")
            return false
        }
        var recipe = recipeMgr.loadRecipe(recipeId)
        if (!recipe || !recipe.parameters) {
            statusText = recipeMgr.lastError || Language.text("相机参数预设内容无效")
            return false
        }
        var plan = migrationPlanFor(recipe)
        var migrated = plan.parameters || ({})
        var keys = Object.keys(migrated)
        var appliedRows = arrayLikeRows(plan.applied)
        var skippedRows = arrayLikeRows(plan.skipped)
        if (keys.length === 0 && appliedRows.length === 0
                && skippedRows.length === 0) {
            statusText = Language.text("预设没有可迁移的兼容参数")
            return false
        }
        if (appliedRows.length > 0 || skippedRows.length > 0) {
            pendingMigrationPlan = plan
            pendingMigrationRecipe = recipe
            cameraMigrationDialog.openWith(plan, recipe.name || "")
            return true
        }
        return applyMigrationPlan(recipe, plan)
    }

    function arrayLikeRows(value) {
        var rows = []
        if (!value || typeof value !== "object")
            return rows
        var length = Number(value.length || 0)
        for (var i = 0; i < length; ++i)
            rows.push(value[i])
        return rows
    }

    function migrationPlanFor(recipe) {
        var plan = null
        if (typeof recipeMgr.migrationPlan === "function")
            plan = recipeMgr.migrationPlan(recipe, selectedCameraInfo)
        if (!plan || typeof plan !== "object") {
            var migrated = null
            if (typeof recipeMgr.migrateParameters === "function")
                migrated = recipeMgr.migrateParameters(recipe, selectedCameraInfo)
            if (!migrated || typeof migrated !== "object")
                migrated = CameraParameters.migrateParameters(
                            parameterSchema, recipe.parameters)
            plan = {
                ok: true,
                matched: false,
                parameters: migrated || ({}),
                applied: [],
                skipped: []
            }
        }
        if (!plan.parameters || typeof plan.parameters !== "object")
            plan.parameters = ({})
        return plan
    }

    function applyMigrationPlan(recipe, plan) {
        var migrated = plan && plan.parameters && typeof plan.parameters === "object"
                ? plan.parameters : ({})
        var keys = Object.keys(migrated)
        if (keys.length === 0) {
            statusText = Language.text("预设没有可迁移的兼容参数")
            return false
        }
        // Migration is intentionally a new draft: the original preset file is
        // never rewritten by this path.
        selectedRecipeId = ""
        recipeNameField.text = ((recipe && recipe.name) || "") + " "
                + Language.text("迁移")
        parameterResetRevision += 1
        parameterError = ""
        backendFieldErrors = ({})
        for (var m = 0; m < keys.length; ++m)
            parameterForm.setDraftValue(
                        keys[m], CameraParameters.cloneValue(migrated[keys[m]]))
        updatePendingCount()
        var changed = parameterForm.dirtyCount
        statusText = changed > 0
                ? Language.text("已迁移") + " " + keys.length + " "
                  + Language.text("项兼容参数，原预设未修改，点击应用参数")
                : Language.text("兼容项与当前参数一致，无需应用")
        return true
    }

    function clearPendingMigration() {
        pendingMigrationPlan = ({})
        pendingMigrationRecipe = ({})
    }

    function applyPendingMigration() {
        var plan = pendingMigrationPlan
        var recipe = pendingMigrationRecipe
        clearPendingMigration()
        cameraMigrationDialog.close()
        if (!plan || typeof plan !== "object")
            return false
        return applyMigrationPlan(recipe || ({}), plan)
    }

    function deleteRecipe(recipeId) {
        if (!recipeMgr) {
            statusText = Language.text("相机参数预设管理器不可用")
            return false
        }
        if (!recipeMgr.deleteRecipe(recipeId)) {
            statusText = recipeMgr.lastError || Language.text("相机参数预设删除失败")
            return false
        }
        if (selectedRecipeId === recipeId) {
            selectedRecipeId = ""
            recipeNameField.text = ""
        }
        statusText = Language.text("相机参数预设已删除")
        reloadRecipes()
        return true
    }

    function requestDeleteRecipe(recipeId) {
        if (!recipeMgr) {
            statusText = Language.text("相机参数预设管理器不可用")
            return false
        }
        var targetId = String(recipeId || "")
        var targetName = ""
        for (var i = 0; i < recipeModel.count; ++i) {
            if (recipeModel.get(i).recipeId === targetId) {
                targetName = recipeModel.get(i).recipeName
                break
            }
        }
        pendingDeleteRecipeId = targetId
        pendingDeleteRecipeName = targetName
        recipeDeleteConfirm.open()
        return true
    }

    function cancelDeleteRecipe() {
        recipeDeleteConfirm.close()
        pendingDeleteRecipeId = ""
        pendingDeleteRecipeName = ""
    }

    function confirmDeleteRecipe() {
        var id = pendingDeleteRecipeId
        recipeDeleteConfirm.close()
        pendingDeleteRecipeId = ""
        pendingDeleteRecipeName = ""
        if (id !== "")
            return deleteRecipe(id)
        return false
    }

    Component.onCompleted: {
        reloadCameras()
        reloadRecipes()
    }

    Connections {
        target: root.cameraMgr
        function onCamerasChanged() { root.reloadCameras() }
    }

    Connections {
        target: root.recipeMgr
        function onRecipesChanged() { root.reloadRecipes() }
    }

    Connections {
        target: parameterForm
        function onDraftChanged() { root.updatePendingCount() }
        function onFieldEdited(key) {
            root.parameterError = ""
            if (key === "frameRate")
                root.restartPreviewInterval()
        }
    }

    component PanelButton: FluentActionButton {
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 12

        FluentPageHeader {
            title: Language.text("相机工作台")
            section: Language.text("设备")
            subtitle: Language.text("采集预览、参数调整与预设管理")
            iconName: "camera"

            FluentStatusPill {
                Layout.alignment: Qt.AlignVCenter
                status: root.selectedCamera === "" ? "offline"
                        : root.selectedCameraConnected ? "run" : "offline"
                text: root.selectedCamera === ""
                      ? Language.text("未选择")
                      : root.selectedCameraConnected
                        ? Language.text("已连接") : Language.text("未连接")
            }

            PanelButton {
                label: Language.text("重载插件")
                iconName: "refresh"
                available: root.cameraMgr !== null && !root.executionActive
                           && AuthManager.authenticated
                           && AuthManager.can("camera.configure")
                onClicked: root.reloadPlugins()
            }
            PanelButton {
                label: Language.text("刷新")
                iconName: "refresh"
                onClicked: {
                    root.reloadCameras()
                    if (root.recipeMgr)
                        root.recipeMgr.refresh()
                    root.reloadRecipes()
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: Theme.panel
                radius: Theme.cardRadius
                border.width: 0

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.leftMargin: 12
                            Layout.rightMargin: 12
                            Layout.topMargin: 10
                            spacing: 8

                            FluentComboBox {
                                id: cameraSelector
                                Layout.preferredWidth: Math.max(118, Math.min(196, root.width - 900))
                                compact: true
                                model: cameraModel
                                textRole: "cameraName"
                                accessibleLabel: Language.text("相机")
                                currentIndex: {
                                    for (var i = 0; i < cameraModel.count; ++i) {
                                        if (cameraModel.get(i).cameraName === root.selectedCamera)
                                            return i
                                    }
                                    return -1
                                }
                                onActivated: function(index) {
                                    if (index >= 0)
                                        root.selectCamera(cameraModel.get(index).cameraName)
                                }
                                ToolTip.visible: hovered
                                ToolTip.delay: 600
                                ToolTip.text: Language.text("选择相机")
                            }
                            FluentProgressRing {
                                visible: root.cameraBusy
                                indeterminate: true
                                diameter: 14
                                thickness: 2
                                Layout.preferredWidth: 14
                                Layout.preferredHeight: 14
                            }
                            Label {
                                Layout.fillWidth: true
                                text: Language.status(root.statusText)
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                elide: Text.ElideRight
                            }
                            PanelButton {
                                label: root.selectedCameraConnected ? Language.text("断开") : Language.text("连接")
                                available: !root.cameraBusy
                                onClicked: {
                                    if (!root.cameraMgr || root.selectedCamera === "")
                                        return
                                    root.cameraBusy = true
                                    if (root.selectedCameraConnected)
                                        root.cameraMgr.disconnectCamera(root.selectedCamera)
                                    else
                                        root.cameraMgr.connectCamera(root.selectedCamera)
                                    root.statusText = root.selectedCameraConnected
                                            ? Language.text("正在断开相机")
                                            : Language.text("正在连接相机")
                                }
                            }
                            FluentSwitch {
                                objectName: "cameraContinuousPreviewSwitch"
                                text: Language.text("连续预览")
                                checked: root.continuousPreview
                                enabled: root.selectedCameraConnected || root.continuousPreview
                                Layout.preferredWidth: Math.max(110, implicitWidth)
                                Layout.minimumWidth: implicitWidth
                                onToggled: root.continuousPreview = checked
                            }
                            PanelButton {
                                label: Language.text("采集预览")
                                available: !root.cameraBusy
                                onClicked: root.capturePreview()
                            }
                        }

                        Rectangle {
                            id: previewPanel
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.leftMargin: 12
                            Layout.rightMargin: 12
                            Layout.bottomMargin: 12
                            color: Theme.editor
                            radius: Theme.controlRadius
                            border.width: 1
                            border.color: Theme.border
                            clip: true

                            Item {
                                id: previewViewport
                                anchors.fill: parent
                                anchors.margins: 4
                                clip: true

                                Item {
                                    id: previewTransform
                                    x: root.previewOffsetX
                                    y: root.previewOffsetY
                                    width: previewViewport.width
                                    height: previewViewport.height
                                    transform: Scale {
                                        origin.x: 0
                                        origin.y: 0
                                        xScale: root.previewZoom
                                        yScale: root.previewZoom
                                    }

                                    Image {
                                        id: previewImage
                                        objectName: "cameraPreviewImage"
                                        anchors.fill: parent
                                        fillMode: Image.PreserveAspectFit
                                        cache: false
                                        asynchronous: true
                                        source: root.previewUrl
                                        sourceSize.width: Math.max(
                                            1, Math.round(previewViewport.width
                                                          * root.previewDecodeScale))
                                        sourceSize.height: Math.max(
                                            1, Math.round(previewViewport.height
                                                          * root.previewDecodeScale))
                                    }
                                }

                                MouseArea {
                                    id: previewMouseArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton
                                    cursorShape: root.previewZoom > 1.001
                                                 ? (dragging ? Qt.ClosedHandCursor
                                                             : Qt.OpenHandCursor)
                                                 : Qt.ArrowCursor
                                    property real lastX: 0
                                    property real lastY: 0
                                    property bool dragging: false

                                    onPressed: function(mouse) {
                                        dragging = root.previewZoom > 1.001
                                        lastX = mouse.x
                                        lastY = mouse.y
                                    }
                                    onPositionChanged: function(mouse) {
                                        if (!dragging)
                                            return
                                        root.previewOffsetX += mouse.x - lastX
                                        root.previewOffsetY += mouse.y - lastY
                                        lastX = mouse.x
                                        lastY = mouse.y
                                    }
                                    onReleased: dragging = false
                                    onCanceled: dragging = false
                                    onWheel: function(wheel) {
                                        wheel.accepted = true
                                        var factor = wheel.angleDelta.y > 0 ? 1.15 : 0.87
                                        root.zoomPreviewBy(factor, wheel.x, wheel.y)
                                    }
                                    onDoubleClicked: root.resetPreviewView()
                                }

                                FluentEmptyState {
                                    anchors.centerIn: parent
                                    visible: root.previewUrl === ""
                                             || previewImage.status === Image.Error
                                    iconName: previewImage.status === Image.Error
                                              ? "error" : "camera"
                                    title: previewImage.status === Image.Error
                                           ? Language.text("图像加载失败")
                                           : Language.text("暂无预览")
                                    description: previewImage.status === Image.Error
                                                 ? Language.text("检查相机连接后重新采集")
                                                 : Language.text("连接相机后采集或打开连续预览")
                                    actionText: previewImage.status === Image.Error
                                                ? Language.text("重新采集") : ""
                                    onActionTriggered: root.capturePreview()
                                }

                                Rectangle {
                                    id: previewStateBadge
                                    objectName: "cameraPreviewStateBadge"
                                    z: 3
                                    anchors.top: parent.top
                                    anchors.left: parent.left
                                    anchors.margins: 10
                                    width: previewStateRow.implicitWidth + 14
                                    height: 22
                                    radius: Theme.radiusSmall
                                    color: root.previewStateBackground
                                    border.width: 1
                                    border.color: root.previewStateColor
                                    Accessible.role: Accessible.StaticText
                                    Accessible.name: root.previewStateText

                                    RowLayout {
                                        id: previewStateRow
                                        anchors.centerIn: parent
                                        spacing: 5

                                        FluentStateMark {
                                            Layout.alignment: Qt.AlignVCenter
                                            size: 9
                                            status: root.previewStateShape
                                            color: root.previewStateColor
                                            pulse: root.previewState === "loading"
                                        }
                                        Label {
                                            text: root.previewStateText
                                            color: root.previewStateColor
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontCaption
                                            font.weight: Font.DemiBold
                                        }
                                    }
                                }

                                Rectangle {
                                    id: previewViewerToolbar
                                    objectName: "cameraPreviewViewerToolbar"
                                    z: 4
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    anchors.margins: 10
                                    width: previewViewerControls.implicitWidth + 8
                                    height: 34
                                    radius: Theme.radiusXLarge
                                    color: Theme.surfaceRaised
                                    border.width: 1
                                    border.color: Theme.borderStrong

                                    RowLayout {
                                        id: previewViewerControls
                                        anchors.centerIn: parent
                                        spacing: 2

                                        FluentButton {
                                            objectName: "cameraPreviewZoomOutButton"
                                            compact: true
                                            kind: "subtle"
                                            iconName: "minus"
                                            label: ""
                                            available: root.previewZoom
                                                       > root.previewMinZoom + 0.001
                                            onClicked: root.zoomPreviewBy(0.8)
                                            ToolTip.visible: hovered
                                            ToolTip.delay: 450
                                            ToolTip.text: Language.text("缩小")
                                        }
                                        FluentButton {
                                            objectName: "cameraPreviewZoomResetButton"
                                            compact: true
                                            kind: "subtle"
                                            label: root.previewZoomPercent + "%"
                                            Accessible.name: Language.text("恢复视图到 100%")
                                            onClicked: root.resetPreviewView()
                                            ToolTip.visible: hovered
                                            ToolTip.delay: 450
                                            ToolTip.text: Language.text("恢复到 100%")
                                        }
                                        FluentButton {
                                            objectName: "cameraPreviewZoomInButton"
                                            compact: true
                                            kind: "subtle"
                                            iconName: "plus"
                                            label: ""
                                            available: root.previewZoom
                                                       < root.previewMaxZoom - 0.001
                                            onClicked: root.zoomPreviewBy(1.25)
                                            ToolTip.visible: hovered
                                            ToolTip.delay: 450
                                            ToolTip.text: Language.text("放大")
                                        }
                                        FluentButton {
                                            objectName: "cameraPreviewFitButton"
                                            compact: true
                                            kind: "subtle"
                                            iconName: "refresh"
                                            label: ""
                                            onClicked: root.resetPreviewView()
                                            ToolTip.visible: hovered
                                            ToolTip.delay: 450
                                            ToolTip.text: Language.text("适应窗口并重置视图")
                                        }
                                        FluentButton {
                                            objectName: "cameraPreviewHoldButton"
                                            compact: true
                                            kind: "subtle"
                                            iconName: root.continuousPreview ? "pause" : "run"
                                            label: root.continuousPreview
                                                   ? Language.text("冻结")
                                                   : Language.text("继续")
                                            available: root.continuousPreview
                                                       || root.selectedCameraConnected
                                            onClicked: {
                                                if (root.continuousPreview) {
                                                    root.continuousPreview = false
                                                } else {
                                                    root.previewFrozen = false
                                                    root.continuousPreview = true
                                                }
                                            }
                                            ToolTip.visible: hovered
                                            ToolTip.delay: 450
                                            ToolTip.text: root.continuousPreview
                                                          ? Language.text("冻结")
                                                          : Language.text("继续")
                                        }
                                    }
                                }
                            }
                        }

                }
            }

            ColumnLayout {
                Layout.preferredWidth: 300
                Layout.maximumWidth: 300
                Layout.minimumWidth: 270
                Layout.fillHeight: true
                spacing: 8

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 164
                    radius: Theme.cardRadius
                    color: Theme.panel
                    border.width: 1
                    border.color: Theme.border

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 4

                        FluentPanelHeader {
                            title: Language.text("相机")
                            meta: cameraModel.count + " " + Language.text("台")
                        }

                        ListView {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            visible: cameraModel.count > 0
                            model: cameraModel
                            spacing: 2
                            ScrollBar.vertical: FluentScrollBar { }

                            delegate: Rectangle {
                                id: cameraRow
                                required property string cameraName

                                width: ListView.view.width
                                height: 42
                                radius: Theme.controlRadius
                                color: root.selectedCamera === cameraName
                                       ? Theme.selection
                                       : cameraHover.containsMouse ? Theme.hover
                                                                   : "transparent"
                                border.width: 1
                                border.color: activeFocus ? Theme.focusRingOuter
                                              : root.selectedCamera === cameraName
                                                ? Theme.accentLine : "transparent"
                                activeFocusOnTab: true
                                Accessible.role: Accessible.Button
                                Accessible.name: cameraRow.cameraName
                                Accessible.description: root.cameraInfo(cameraRow.cameraName).connected === true
                                                        ? Language.text("已连接")
                                                        : Language.text("未连接")
                                Accessible.onPressAction: root.selectCamera(cameraRow.cameraName)
                                Keys.onReturnPressed: root.selectCamera(cameraRow.cameraName)
                                Keys.onSpacePressed: root.selectCamera(cameraRow.cameraName)

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 7
                                    spacing: 7

                                    FluentStateMark {
                                        Layout.alignment: Qt.AlignVCenter
                                        size: 9
                                        status: root.cameraInfo(cameraRow.cameraName).connected === true
                                                ? "run" : "offline"
                                        color: root.cameraInfo(cameraRow.cameraName).connected === true
                                               ? Theme.success : Theme.textMuted
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 0
                                        Label {
                                            Layout.fillWidth: true
                                            text: cameraRow.cameraName
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontTable
                                            font.weight: Font.Medium
                                            elide: Text.ElideRight
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: (root.cameraInfo(cameraRow.cameraName).providerId || "camera")
                                                  + " · "
                                                  + (root.cameraInfo(cameraRow.cameraName).connected === true
                                                     ? Language.text("已连接")
                                                     : Language.text("未连接"))
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            elide: Text.ElideRight
                                        }
                                    }
                                }

                                MouseArea {
                                    id: cameraHover
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        cameraRow.forceActiveFocus()
                                        root.selectCamera(cameraRow.cameraName)
                                    }
                                }
                            }
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: cameraModel.count === 0

                            FluentEmptyState {
                                anchors.centerIn: parent
                                width: Math.min(parent.width - 12, 240)
                                iconName: "camera"
                                title: Language.text("没有可用相机")
                                description: Language.text("检查插件后刷新")
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: Theme.cardRadius
                    color: Theme.panel
                    border.width: 1
                    border.color: Theme.border

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 4

                        FluentPanelHeader {
                            title: Language.text("采集参数")
                            meta: root.selectedCamera === ""
                                  ? "—"
                                  : root.parameterSchema.inferred === true
                                    ? Language.text("推断")
                                    : (root.schemaId !== ""
                                       ? root.schemaId : root.selectedCamera)
                        }

                        ScrollView {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            contentWidth: availableWidth
                            ScrollBar.vertical: FluentScrollBar { }

                            ColumnLayout {
                                width: Math.max(0, parent.width - 8)
                                spacing: 8

                                Label {
                                    Layout.fillWidth: true
                                    Layout.topMargin: 24
                                    visible: root.selectedCamera === ""
                                    text: Language.text("选择相机后开始调参")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    horizontalAlignment: Text.AlignHCenter
                                    wrapMode: Text.Wrap
                                }
                                CameraParameterFormWidget {
                                    id: parameterForm
                                    objectName: "cameraParameterForm"
                                    Layout.fillWidth: true
                                    visible: root.selectedCamera !== ""
                                    schema: root.parameterSchema
                                    values: root.workingParameters
                                    fieldErrors: root.backendFieldErrors
                                    resetRevision: root.parameterResetRevision
                                }
                                FluentInfoBar {
                                    Layout.fillWidth: true
                                    visible: root.parameterError !== ""
                                    severity: "error"
                                    title: Language.text("参数无效")
                                    message: root.parameterError
                                    closable: true
                                    onClosed: root.parameterError = ""
                                }
                                FluentInfoBar {
                                    objectName: "cameraSchemaNotice"
                                    Layout.fillWidth: true
                                    visible: root.schemaNotice !== ""
                                    severity: "warning"
                                    title: Language.text("Schema 已变化")
                                    message: root.schemaNotice
                                    closable: true
                                    onClosed: root.schemaNotice = ""
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: Theme.lineSoft
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            FluentStateMark {
                                Layout.alignment: Qt.AlignVCenter
                                size: 9
                                status: root.selectedCamera === "" ? "offline"
                                        : root.activeParameterError !== "" ? "fault"
                                        : root.hasPendingParameterChanges ? "busy" : "ok"
                                pulse: root.cameraBusy
                                       || (root.hasPendingParameterChanges
                                           && root.activeParameterError === "")
                            }
                            Label {
                                Layout.fillWidth: true
                                text: root.selectedCamera === ""
                                      ? Language.text("选择相机后开始调参")
                                      : root.activeParameterError !== ""
                                        ? Language.text("参数无效")
                                        : root.hasPendingParameterChanges
                                          ? root.pendingParameterCount + " "
                                            + Language.text("项未应用")
                                          : Language.text("参数已同步")
                                color: root.activeParameterError !== "" ? Theme.danger
                                       : root.hasPendingParameterChanges
                                         ? Theme.warning : Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }
                            PanelButton {
                                objectName: "cameraRevertButton"
                                label: Language.text("放弃")
                                available: !root.cameraBusy
                                           && root.hasPendingParameterChanges
                                onClicked: root.revertParameters()
                            }
                            PanelButton {
                                objectName: "cameraApplyButton"
                                label: Language.text("应用")
                                primary: true
                                available: !root.cameraBusy
                                           && root.hasPendingParameterChanges
                                           && root.activeParameterError === ""
                                onClicked: root.applyParameters()
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 204
                    radius: Theme.cardRadius
                    color: Theme.panel
                    border.width: 1
                    border.color: Theme.border

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Label {
                                Layout.fillWidth: true
                                text: Language.text("参数预设")
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontControl
                                font.weight: Font.DemiBold
                            }
                            PanelButton {
                                label: Language.text("新建")
                                onClicked: root.newRecipe()
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            FluentTextField {
                                id: recipeNameField
                                Layout.preferredWidth: 180
                                Layout.minimumWidth: 120
                                Layout.maximumWidth: 180
                                Layout.fillWidth: true
                                Layout.preferredHeight: 28
                                placeholderText: Language.text("预设名称")
                                font.pixelSize: Theme.fontTable
                            }
                            Item { Layout.fillWidth: true }
                            PanelButton {
                                label: Language.text("保存")
                                iconName: "save"
                                onClicked: root.saveCurrentRecipe()
                            }
                        }

                        ScrollView {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            id: recipeScroll
                            clip: true
                            contentWidth: recipeColumn.width
                            ScrollBar.vertical: FluentScrollBar { }

                            ColumnLayout {
                                id: recipeColumn
                                width: recipeScroll.availableWidth
                                spacing: 2

                                Repeater {
                                    model: recipeModel
                                    Rectangle {
                                        id: recipeRow
                                        required property string recipeId
                                        required property string recipeName
                                        required property string cameraName
                                        required property bool compatible
                                        required property string compatText
                                        required property string compatTone
                                        required property string compatReason
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 44
                                        radius: Theme.controlRadius
                                        color: root.selectedRecipeId === recipeId
                                               ? Theme.selection
                                               : recipeHover.containsMouse ? Theme.hover
                                                                           : Theme.surface
                                        border.width: 1
                                        border.color: root.selectedRecipeId === recipeId
                                                      ? Theme.accentLine : Theme.border

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 7
                                            anchors.rightMargin: 3
                                            spacing: 4

                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                spacing: 1

                                                Label {
                                                    Layout.fillWidth: true
                                                    text: recipeRow.recipeName
                                                    color: Theme.textPrimary
                                                    font.family: Theme.fontFamily
                                                    font.pixelSize: Theme.fontCaption
                                                    font.weight: Font.Medium
                                                    elide: Text.ElideRight
                                                }
                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    spacing: 4

                                                    FluentTag {
                                                        objectName: "cameraRecipeCompat_"
                                                                    + recipeRow.recipeId
                                                        Layout.alignment: Qt.AlignVCenter
                                                        text: recipeRow.compatText
                                                        tone: recipeRow.compatTone
                                                        HoverHandler { id: compatHover }
                                                        ToolTip.visible: compatHover.hovered
                                                        ToolTip.delay: 450
                                                        ToolTip.text: recipeRow.compatReason !== ""
                                                                      ? recipeRow.compatReason
                                                                      : recipeRow.compatText
                                                    }
                                                    Label {
                                                        Layout.fillWidth: true
                                                        Layout.minimumWidth: 0
                                                        visible: recipeRow.compatReason !== ""
                                                        text: recipeRow.compatReason
                                                        color: recipeRow.compatible
                                                               ? Theme.textMuted
                                                               : Theme.warning
                                                        font.family: Theme.fontFamily
                                                        font.pixelSize: Theme.fontMicro
                                                        elide: Text.ElideRight
                                                    }
                                                }
                                            }
                                            PanelButton {
                                                objectName: "cameraRecipeLoad_"
                                                            + recipeRow.recipeId
                                                label: recipeRow.compatible
                                                       ? Language.text("载入")
                                                       : Language.text("迁移兼容项")
                                                onClicked: {
                                                    if (recipeRow.compatible)
                                                        root.loadRecipe(recipeRow.recipeId)
                                                    else
                                                        root.migrateRecipe(recipeRow.recipeId)
                                                }
                                                ToolTip.visible: hovered
                                                ToolTip.delay: 450
                                                ToolTip.text: recipeRow.compatible
                                                              ? Language.text("载入预设到当前相机")
                                                              : Language.text("只迁移当前 schema 兼容字段，不修改原预设文件")
                                            }
                                            PanelButton {
                                                label: Language.text("删")
                                                danger: true
                                                onClicked: root.requestDeleteRecipe(recipeRow.recipeId)
                                            }
                                        }

                                        MouseArea {
                                            id: recipeHover
                                            anchors.fill: parent
                                            z: -1
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.loadRecipe(recipeRow.recipeId)
                                        }
                                    }
                                }

                                Label {
                                    objectName: "cameraRecipeEmptyState"
                                    Layout.fillWidth: true
                                    visible: recipeModel.count === 0
                                    text: Language.text("还没有相机参数预设")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    horizontalAlignment: Text.AlignHCenter
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Popup {
        id: recipeDeleteConfirm
        objectName: "recipeDeleteConfirm"

        anchors.centerIn: Overlay.overlay
        width: 360
        modal: true
        closePolicy: Popup.CloseOnEscape
        padding: 20

        FluentPopupTransition {
            id: recipeDeletePopupTransition
            target: recipeDeleteConfirm
            riseDistance: 12
        }
        enter: recipeDeletePopupTransition.enterTransition
        exit: recipeDeletePopupTransition.exitTransition
        onClosed: {
            root.pendingDeleteRecipeId = ""
            root.pendingDeleteRecipeName = ""
        }

        contentItem: ColumnLayout {
            spacing: 12
            Label {
                Layout.fillWidth: true
                text: Language.text("确定删除相机参数预设？")
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.weight: Font.DemiBold
                wrapMode: Text.Wrap
            }
            Label {
                objectName: "recipeDeleteName"
                Layout.fillWidth: true
                text: root.pendingDeleteRecipeName
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                font.weight: Font.DemiBold
                wrapMode: Text.Wrap
            }
            Label {
                Layout.fillWidth: true
                text: Language.text("删除后该预设不可恢复。")
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                wrapMode: Text.Wrap
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                FluentButton {
                    objectName: "recipeDeleteCancelButton"
                    label: Language.text("取消")
                    onClicked: root.cancelDeleteRecipe()
                }
                FluentButton {
                    objectName: "recipeDeleteConfirmButton"
                    label: Language.text("删除")
                    kind: "danger"
                    onClicked: root.confirmDeleteRecipe()
                }
            }
        }
        background: Rectangle {
            color: Theme.panel
            radius: Theme.dialogRadius
            border.color: Theme.borderStrong
            border.width: 1
            FluentElevation {
                level: "overlay"
                target: recipeDeleteConfirm
            }
        }
    }

    CameraMigrationDialog {
        id: cameraMigrationDialog
        objectName: "cameraMigrationDialog"
        onApplyRequested: root.applyPendingMigration()
        onClosed: root.clearPendingMigration()
    }

    Rectangle {
        id: toast
        z: 200
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 72
        width: toastRow.implicitWidth + 24
        height: 34
        radius: 17
        visible: root.toastVisible
        opacity: root.toastVisible ? 1 : 0
        scale: root.toastVisible ? 1 : 0.98
        color: Theme.surfaceRaised
        border.width: 1
        border.color: Theme.borderStrong

        Behavior on opacity { NumberAnimation { duration: Theme.motionFast } }
        Behavior on scale {
            NumberAnimation { duration: Theme.motionFast; easing.type: Theme.easingEnter }
        }

        RowLayout {
            id: toastRow
            anchors.centerIn: parent
            spacing: 8

            FluentStateMark {
                size: 9
                status: "ok"
            }
            Label {
                text: root.toastMessage
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontCaption
                font.weight: Font.DemiBold
            }
        }
    }
}
