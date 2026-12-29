pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import com.lcy.language
import com.lcy.theme
import com.lcy.core
import "../components"
import "../dialogs"

// 平面标定工作台：9 点仿射、12 点带 R 旋转、映射标定（源图→目标图）。
// 特征点可由脚本自动提取（image.findBlobs / image.gray），也可在图上补点。
Item {
    id: root

    property var cameraMgr: null
    property var calibrationMgr: null
    property var motionManager: null
    property int revision: 0
    property string calibrationType: "affine9"
    property string sourceCamera: ""
    property string targetCamera: ""
    property string sourceImagePath: ""
    property string targetImagePath: ""
    property int sourceImageWidth: 0
    property int sourceImageHeight: 0
    property string sourceImageLoadError: ""
    property int targetImageWidth: 0
    property int targetImageHeight: 0
    property string targetImageLoadError: ""
    property bool busy: false
    property string busySide: ""
    property string pendingCaptureCamera: ""
    property string statusText: ""
    property string profileName: Language.text("标定1")
    property bool profileNameUserModified: false
    property int pendingModeIndex: -1
    property var fitResult: ({})
    property real pendingSourceX: -1
    property real pendingSourceY: -1
    property string featureScript: Language.english
            ? "function findFeatures() {\n"
              + "    // Dark blobs on light background: threshold 128, area 80~200000;\n"
              + "    // set the last argument to true for bright features\n"
              + "    return image.findBlobs(128, 80, 200000, false);\n}"
            : "function findFeatures() {\n"
              + "    // 亮底黑圆/黑点：阈值 128，面积 80~200000；亮特征把最后参数改成 true\n"
              + "    return image.findBlobs(128, 80, 200000, false);\n}"
    property string xAxisId: ""
    property string yAxisId: ""
    property string rAxisId: ""
    property bool invertX: false
    property bool invertY: false
    property bool invertR: false
    property bool axisMappingInitialized: false
    property int pendingAxisPoint: -1
    // 本地图片目录与列表
    property string imageDirectory: ""
    property var localImages: []
    property string localImageSlot: "source"
    property var mappingStatus: ({
        configured: false,
        enabled: false,
        source: "",
        profileName: "",
        filePath: "",
        fileName: "",
        mappingName: "",
        modelType: "",
        displayName: "",
        available: false,
        error: ""
    })
    property string mappingActionError: ""
    property int mappingFailureCount: 0
    property string mappingFailureMessage: ""
    property int mappingRevision: 0
    property int featureRequestId: 0
    property string featureScriptSide: "source"
    // 标定图像视图：1.0 表示适应窗口，偏移为缩放后图层的屏幕位移
    property real sourceZoom: 1.0
    property real sourcePanX: 0.0
    property real sourcePanY: 0.0
    property real targetZoom: 1.0
    property real targetPanX: 0.0
    property real targetPanY: 0.0
    readonly property real imageMinZoom: 1.0
    readonly property real imageMaxZoom: 8.0
    property string deviceIdText: ""
    property string deviceSerialText: ""
    property string deviceImageWidthText: ""
    property string deviceImageHeightText: ""
    property string deviceRoiXText: ""
    property string deviceRoiYText: ""
    property string deviceRoiWidthText: ""
    property string deviceRoiHeightText: ""
    property bool deviceBindingDirty: false
    property var deviceValidation: ({})
    property var verificationHistoryRows: []
    property string verificationErrorText: "0.100"
    property bool verificationAccepted: true
    property string verificationOperatorText: ""
    property string verificationNoteText: ""
    property int verificationRevision: 0

    readonly property bool isMapping: calibrationType === "mapping"
    readonly property int requiredPoints: calibrationType === "affine9" ? 9
                                           : calibrationType === "rotation12" ? 12 : 4
    readonly property bool imageMappingConfigured: mappingStatus.configured === true
    readonly property bool imageMappingEnabled: mappingStatus.enabled === true
    readonly property bool imageMappingAvailable: mappingStatus.available === true
    readonly property bool activeMappingError: !isMapping
            && (mappingFailureCount > 0
                || (imageMappingEnabled && !imageMappingAvailable))
    readonly property string imageMappingSource: String(mappingStatus.source || "")
    readonly property string imageMappingProfileName: String(mappingStatus.profileName || "")
    readonly property string imageMappingFilePath: String(mappingStatus.filePath || "")
    readonly property string imageMappingFileName: String(mappingStatus.fileName || "")
    readonly property string currentImageName: {
        var path = String(sourceImagePath || "")
        var index = Math.max(path.lastIndexOf("/"), path.lastIndexOf("\\"))
        return index >= 0 ? path.substring(index + 1) : path
    }
    readonly property string targetImageName: {
        var path = String(targetImagePath || "")
        var index = Math.max(path.lastIndexOf("/"), path.lastIndexOf("\\"))
        return index >= 0 ? path.substring(index + 1) : path
    }
    readonly property string currentMappingError: {
        if (mappingActionError !== "")
            return mappingActionError
        var statusError = String(mappingStatus.error || "")
        if (statusError !== "")
            return statusError
        if (imageMappingEnabled && mappingFailureMessage !== "")
            return mappingFailureMessage
        return ""
    }
    readonly property var modeKeys: ["affine9", "rotation12", "mapping"]
    readonly property var cameraNames: {
        revision
        return cameraMgr ? cameraMgr.cameraNames() : []
    }
    readonly property var profileNames: {
        revision
        var result = []
        var profiles = calibrationMgr ? calibrationMgr.profiles : []
        for (var i = 0; i < profiles.length; ++i)
            result.push(String(profiles[i].name || ""))
        return result
    }
    readonly property var configuredAxes: {
        revision
        var result = []
        var axes = motionManager ? motionManager.axes : []
        var seen = ({})
        for (var i = 0; i < axes.length; ++i) {
            var id = String(axes[i].id || "").trim().toUpperCase()
            if (id === "" || seen[id] === true)
                continue
            seen[id] = true
            var displayName = String(axes[i].name || "").trim()
            var compactName = displayName.replace(/\s+/g, "")
            var isGeneratedDefaultName = compactName === id + "轴"
                    || compactName === id + "Axis"
            result.push({
                id: id,
                label: displayName !== "" && displayName !== id && !isGeneratedDefaultName
                       ? id + " · " + displayName : id
            })
        }
        return result
    }
    readonly property var availableAxisIds: {
        var result = []
        for (var i = 0; i < configuredAxes.length; ++i)
            result.push(String(configuredAxes[i].id))
        return result
    }
    readonly property var missingAxisIds: {
        var result = []
        var selected = [xAxisId, yAxisId, rAxisId]
        for (var i = 0; i < selected.length; ++i) {
            var id = String(selected[i] || "").trim().toUpperCase()
            if (id !== "" && availableAxisIds.indexOf(id) < 0
                    && result.indexOf(id) < 0)
                result.push(id)
        }
        return result
    }
    readonly property var axisOptions: {
        var result = [{ id: "", label: Language.text("不映射") }]
        for (var i = 0; i < configuredAxes.length; ++i)
            result.push(configuredAxes[i])
        var selected = [xAxisId, yAxisId, rAxisId]
        for (var j = 0; j < selected.length; ++j) {
            var id = String(selected[j] || "").trim().toUpperCase()
            if (id === "" || availableAxisIds.indexOf(id) >= 0)
                continue
            var present = false
            for (var k = 0; k < result.length; ++k) {
                if (String(result[k].id) === id) {
                    present = true
                    break
                }
            }
            if (!present)
                result.push({ id: id,
                              label: id + " · " + Language.text("当前配置中不存在") })
        }
        return result
    }
    readonly property bool showRAxisColumn: !isMapping
            && (calibrationType === "rotation12" || rAxisId !== "")
    readonly property var selectedProfileData: {
        revision
        return profileInfo(profileName)
    }
    readonly property int selectedProfileVersion: selectedProfileData
                                                       ? Number(
                                                             selectedProfileData.version
                                                             || 0) : 0
    readonly property string selectedProfileFingerprint: String(
                                                              selectedProfileData
                                                              ? selectedProfileData.deviceFingerprint
                                                                || "" : "")
    readonly property string selectedCalibrationVersion: String(
                                                              selectedProfileData
                                                              ? selectedProfileData.calibrationVersion
                                                                || "" : "")
    readonly property string deviceValidationStatus: {
        if (!profileExists)
            return "missing"
        if (deviceBindingDirty)
            return "dirty"
        var validationProfile = String(deviceValidation
                                       && deviceValidation.profileName !== undefined
                                       ? deviceValidation.profileName : "")
        if (validationProfile === profileName
                && String(deviceValidation.status || "") !== "")
            return String(deviceValidation.status)
        var fallback = String(selectedProfileData
                              ? selectedProfileData.verificationStatus || "" : "")
        return fallback !== "" ? fallback : "unverified"
    }
    readonly property string deviceValidationLabel: {
        switch (deviceValidationStatus) {
        case "verified": return Language.text("已核验")
        case "unverified":
            return deviceValidationMatchesProfile
                    && deviceValidation.matchesDevice === true
                    ? Language.text("设备匹配") : Language.text("待样本核验")
        case "stale": return Language.text("设备已变化")
        case "dirty": return Language.text("待检查")
        default: return Language.text("未绑定方案")
        }
    }
    readonly property string deviceValidationTone: {
        switch (deviceValidationStatus) {
        case "verified": return "success"
        case "unverified":
            return deviceValidationMatchesProfile
                    && deviceValidation.matchesDevice === true
                    ? "success" : "warning"
        case "stale": return "danger"
        case "dirty": return "warning"
        default: return "neutral"
        }
    }
    readonly property bool deviceValidationMatchesProfile: deviceValidation
            && String(deviceValidation.profileName || "") === profileName
    readonly property bool productionReady: deviceValidationStatus === "verified"
                                            && deviceValidationMatchesProfile
                                            && deviceValidation.productionReady === true
    readonly property string deviceValidationFingerprint: {
        var value = String(deviceValidation
                           && deviceValidation.deviceFingerprint !== undefined
                           ? deviceValidation.deviceFingerprint
                           : selectedProfileFingerprint)
        return value
    }
    readonly property string deviceFingerprintShort: {
        var value = deviceValidationFingerprint
        return value !== "" ? value.substring(0, 12) : "—"
    }
    readonly property string calibrationVersionShort: {
        var source = String(deviceValidation
                            && deviceValidation.calibrationVersion !== undefined
                            ? deviceValidation.calibrationVersion
                            : selectedCalibrationVersion)
        if (source === "")
            return "—"
        return source.length > 20 ? source.substring(0, 20) : source
    }
    readonly property var deviceValidationBlockers: deviceValidation
                                                    && deviceValidation.blockers
                                                    ? deviceValidation.blockers : []
    readonly property var deviceValidationWarnings: deviceValidation
                                                    && deviceValidation.warnings
                                                    ? deviceValidation.warnings : []
    readonly property bool verificationInputValid: {
        var error = Number(verificationErrorText)
        return verificationErrorText.trim() !== "" && isFinite(error) && error >= 0
    }
    readonly property string productionAccessLabel: productionReady
            ? Language.text("可投入生产")
            : deviceValidationStatus === "stale"
              || deviceValidationStatus === "missing" ? Language.text("阻止生产")
            : Language.text("待核验")
    readonly property string productionAccessTone: productionReady ? "success"
            : deviceValidationStatus === "stale"
              || deviceValidationStatus === "missing" ? "danger" : "warning"
    readonly property var productionReadinessReport: {
        var cameraList = root.cameraNames
        var revisionDependency = root.revision
        var verificationDependency = root.verificationRevision
        var fallback = {
            ok: false,
            productionReady: false,
            status: cameraList.length > 0 ? "blocked" : "no-cameras",
            requestedCameras: cameraList,
            requestedCameraCount: cameraList.length,
            checkedCameraCount: 0,
            stamps: [],
            blockers: cameraList.length > 0
                      ? [{message: Language.text("当前环境无法汇总标定生产就绪状态")}] : [],
            warnings: [],
            error: ""
        }
        if (!calibrationMgr
                || typeof calibrationMgr.productionReadiness !== "function")
            return fallback
        var profileDependency = calibrationMgr.profiles || []
        var recordDependency = calibrationMgr.verificationRecords || []
        var stateDependency = calibrationMgr.deviceStates || ({})
        if (profileDependency.length < 0 || recordDependency.length < 0
                || Object.keys(stateDependency).length < 0
                || revisionDependency < 0 || verificationDependency < 0)
            return fallback
        return calibrationMgr.productionReadiness(cameraList, true) || fallback
    }
    readonly property int productionNotReadyCount: {
        var report = root.productionReadinessReport || ({})
        var stamps = report.stamps || []
        var count = 0
        for (var i = 0; i < stamps.length; ++i) {
            if (!stamps[i] || stamps[i].productionReady !== true)
                ++count
        }
        return count
    }
    readonly property string stationProductionReadinessLabel: {
        var report = root.productionReadinessReport || ({})
        if (report.status === "ready")
            return Language.text("全部可投产")
        if (report.status === "blocked")
            return Language.english
                    ? root.productionNotReadyCount + " " + Language.text("待处理")
                    : Language.text("待处理") + " " + root.productionNotReadyCount
        return Language.text("未配置相机")
    }
    readonly property string stationProductionReadinessTone: {
        var report = root.productionReadinessReport || ({})
        return report.status === "ready" ? "success"
               : report.status === "blocked" ? "danger" : "neutral"
    }
    readonly property string stationProductionReadinessSummary: {
        var report = root.productionReadinessReport || ({})
        var total = Number(report.requestedCameraCount || 0)
        if (report.status === "ready") {
            if (Language.english)
                return total + (total === 1
                        ? " configured camera passed device matching and independent sample verification and is ready for production."
                        : " configured cameras passed device matching and independent sample verification and are ready for production.")
            return Language.text("已配置的") + " " + total + " "
                    + Language.text("台相机均通过设备匹配与独立样本核验，可投入生产。")
        }
        if (report.status === "blocked") {
            if (Language.english) {
                var pending = root.productionNotReadyCount
                return total + (total === 1
                        ? " configured camera; "
                        : " configured cameras; ") + pending
                        + (pending === 1
                           ? " has not met production requirements. Resolve blockers or re-verify before starting."
                           : " have not met production requirements. Resolve blockers or re-verify before starting.")
            }
            return Language.text("已配置") + " " + total + " "
                    + Language.text("台相机，") + root.productionNotReadyCount + " "
                    + Language.text("台尚未满足生产条件；开工前需补齐或重新核验。")
        }
        return Language.text("当前配方未配置相机；离线样图或模拟输入不占用设备标定。")
    }
    readonly property var stationProductionBlockers: {
        var report = root.productionReadinessReport || ({})
        return report.blockers || []
    }
    readonly property bool canRecordVerification: calibrationMgr !== null
            && profileExists && !busy && verificationInputValid
            && verificationOperatorText.trim() !== ""
    // 标定点表格的四个数值列使用固定等宽：表头与数据行共用同一列宽，
    // 列宽只随可用宽度变化，不随单元格文本/焦点变化，避免输入时相邻列跳动。
    readonly property real pointColumnWidth: {
        var innerWidth = Math.max(0, pointList.width - 12)
        var fixedWidth = 16 + 24 + (!isMapping ? 26 : 0)
                + (showRAxisColumn ? 42 : 0)
        var itemCount = 6 + (!isMapping ? 1 : 0) + (isMapping ? 1 : 0)
                + (showRAxisColumn ? 1 : 0)
        var spacingWidth = (itemCount - 1) * 3
        var available = Math.floor((innerWidth - fixedWidth - spacingWidth) / 4)
        // 映射模式结果区通栏后，短数字也不配超过 148px 的长输入框，余量留给右侧删除键
        return Math.max(28, Math.min(isMapping ? 148 : 100000, available))
    }
    readonly property var mappingProfiles: {
        revision
        var result = []
        var profiles = calibrationMgr ? calibrationMgr.profiles : []
        for (var i = 0; i < profiles.length; ++i) {
            if (String(profiles[i].calibrationType || "") === "mapping")
                result.push(String(profiles[i].name || ""))
        }
        return result
    }
    readonly property var modeLabels: [
        Language.text("9点标定"),
        Language.text("12点旋转标定"),
        Language.text("映射标定")
    ]
    readonly property var modeShortLabels: [
        Language.text("9 点"),
        Language.text("12 点"),
        Language.text("映射")
    ]
    readonly property string currentModeLabel: modeLabels[Math.max(0, modeKeys.indexOf(calibrationType))]
    readonly property bool hasSourceImage: sourceImagePath !== ""
    readonly property bool hasTargetImage: targetImagePath !== ""
    readonly property bool imagesReady: hasSourceImage && (!isMapping || hasTargetImage)
    readonly property bool pointsReady: pointModel.count >= requiredPoints
    readonly property bool fitValid: fitResult !== null && fitResult !== undefined
                                     && fitResult.ok === true
    readonly property bool hasModeData: pointModel.count > 0 || fitValid
    readonly property bool profileExists: profileName.trim() !== ""
                                           && profileNames.indexOf(profileName.trim()) >= 0
    readonly property string defaultProfileName: Language.text("标定1")
    readonly property real residualRms: fitValid ? Number(fitResult.residualRms || 0) : 0
    readonly property real maximumResidual: fitValid ? Number(fitResult.maxResidual || 0) : 0
    readonly property bool fitWithinTolerance: fitValid && residualRms <= 0.5
    readonly property string fittedModelText: {
        if (!fitValid)
            return "—"
        var model = String(fitResult.modelType || "")
        if (model === "affine")
            return Language.text("仿射")
        if (model === "homography")
            return Language.text("单应")
        if (model === "rotation")
            return Language.text("旋转")
        if (model === "similarity")
            return Language.text("相似")
        return model !== "" ? model : "—"
    }
    readonly property string currentStageLabel: {
        for (var i = 0; i < stepModel.length; ++i) {
            if (stepModel[i].state === "now")
                return stepModel[i].label
        }
        return stepModel.length > 0 ? stepModel[stepModel.length - 1].label : ""
    }
    readonly property string headerSummary: currentStageLabel
    readonly property string imageSummary: {
        var source = sourceImageWidth > 0 ? sourceImageWidth + " × " + sourceImageHeight : ""
        var target = targetImageWidth > 0 ? targetImageWidth + " × " + targetImageHeight : ""
        if (!isMapping) {
            if (!hasSourceImage)
                return ""
            return source !== "" ? source : Language.text("加载中")
        }
        if (hasSourceImage && source === "")
            source = Language.text("加载中")
        if (hasTargetImage && target === "")
            target = Language.text("加载中")
        if (source === "" && target === "")
            return ""
        return (source === "" ? "—" : source) + " → " + (target === "" ? "—" : target)
    }
    readonly property string headerStatusText: busy ? Language.text("处理中")
                                                     : activeMappingError ? Language.text("映射错误")
                                                     : fitWithinTolerance ? Language.text("已验证")
                                                     : fitValid ? Language.text("需复核")
                                                     : pointsReady ? Language.text("拟合失败")
                                                     : Language.text("待标定")
    readonly property string headerStatusState: busy ? "busy"
                                                  : activeMappingError ? "fault"
                                                  : fitWithinTolerance ? "ok"
                                                  : fitValid ? "warning"
                                                  : pointsReady ? "fault" : "idle"
    readonly property string headerBadgeTone: headerStatusState === "fault" ? "danger"
                                              : headerStatusState === "warning" ? "warning"
                                              : headerStatusState === "ok" ? "success" : "accent"
    readonly property bool fitHintVisible: !activeMappingError
                                           && (!fitValid || !fitWithinTolerance)
    readonly property string fitHintText: {
        if (!hasSourceImage)
            return Language.text("先采集源图，再标注标定点")
        if (isMapping && !hasTargetImage)
            return Language.text("再采集目标图，然后对应选点")
        if (!pointsReady)
            return Language.text("标定点数量不足")
        if (!fitValid)
            return Language.text("拟合未通过，请检查点位分布")
        return Language.text("RMS 超过 0.5 px，建议重新采集或检查点位")
    }
    readonly property var stepModel: {
        var labels = isMapping
                ? [Language.text("采集图像"), Language.text("对应选点"),
                   Language.text("计算映射"), Language.text("验证误差")]
                : [Language.text("采集图像"), Language.text("标注点位"),
                   Language.text("计算参数"), Language.text("验证误差")]
        var states = [
            imagesReady ? "done" : "now",
            pointsReady ? "done" : (imagesReady ? "now" : "pending"),
            fitValid ? "done" : (pointsReady ? "now" : "pending"),
            fitWithinTolerance ? "done" : (fitValid ? "now" : "pending")
        ]
        var result = []
        for (var i = 0; i < labels.length; ++i)
            result.push({ label: labels[i], state: states[i] })
        return result
    }

    Component.onCompleted: {
        if (cameraNames.length > 0) {
            sourceCamera = cameraNames[0]
            targetCamera = cameraNames[0]
        }
        initializeAxisMapping()
        var savedDirectory = FileConfig.loadSetting("calibration.imageDir")
        if (savedDirectory !== "") {
            imageDirectory = savedDirectory
            refreshLocalImages()
        }
        loadCurrentImageMapping(false)
        recomputeFit()
    }

    onSourceImagePathChanged: resetPaneZoom("source")
    onTargetImagePathChanged: resetPaneZoom("target")
    onSourceImageWidthChanged: fillResolutionFromImage()
    onSourceImageHeightChanged: fillResolutionFromImage()
    onSourceCameraChanged: {
        if (!deviceBindingDirty)
            loadReportedDeviceStateForCamera(sourceCamera)
    }
    onCalibrationTypeChanged: {
        resetPaneZoom("source")
        resetPaneZoom("target")
    }

    component PointNumberField: FluentTextField {
        id: coordinateField

        required property string coordinateText
        property real columnWidth: root.pointColumnWidth
        property bool edited: false

        signal valueCommitted(string value)

        Layout.fillWidth: false
        Layout.preferredWidth: columnWidth
        Layout.minimumWidth: columnWidth
        Layout.maximumWidth: columnWidth
        Layout.preferredHeight: 30
        compact: true
        leftPadding: Theme.inputPaddingH
        rightPadding: 4
        horizontalAlignment: TextInput.AlignLeft
        font.family: Theme.fontFamilyMono
        font.pixelSize: Theme.fontCaption

        Binding on text {
            value: coordinateField.coordinateText
            when: !coordinateField.activeFocus || coordinateField.readOnly
            restoreMode: Binding.RestoreNone
        }

        onReadOnlyChanged: {
            if (readOnly)
                edited = false
        }
        onTextEdited: edited = true
        onEditingFinished: {
            if (!edited || readOnly)
                return
            edited = false
            valueCommitted(text)
        }
    }

    function applyMode(index) {
        if (index < 0 || index >= modeKeys.length)
            return
        calibrationType = modeKeys[index]
        pointModel.clear()
        pendingSourceX = -1
        pendingSourceY = -1
        fitResult = ({})
        mappingActionError = ""
        mappingFailureCount = 0
        mappingFailureMessage = ""
        statusText = ""
        loadCurrentImageMapping(false)
        recomputeFit()
    }

    function cancelModeSwitch() {
        modeSwitchConfirm.close()
        pendingModeIndex = -1
    }

    function confirmModeSwitch() {
        var index = pendingModeIndex
        modeSwitchConfirm.close()
        pendingModeIndex = -1
        if (index >= 0)
            applyMode(index)
    }

    function setMode(index) {
        if (index < 0 || index >= modeKeys.length)
            return false
        if (modeKeys[index] === calibrationType)
            return true
        if (hasModeData) {
            pendingModeIndex = index
            modeSwitchConfirm.open()
            return false
        }
        applyMode(index)
        return true
    }

    function pointsArray() {
        var result = []
        for (var i = 0; i < pointModel.count; ++i) {
            var item = pointModel.get(i)
            result.push({
                pixelX: Number(item.px), pixelY: Number(item.py),
                rawPixelX: Number(item.rawPx !== undefined ? item.rawPx : item.px),
                rawPixelY: Number(item.rawPy !== undefined ? item.rawPy : item.py),
                machineX: Number(item.mx), machineY: Number(item.my),
                machineR: Number(item.mr)
            })
        }
        return result
    }

    function refreshLocalImages() {
        var result = []
        if (imageDirectory !== "") {
            var files = FileConfig.listFiles(imageDirectory)
            for (var i = 0; i < files.length; ++i) {
                if (/\.(png|jpe?g|bmp|tiff?)$/i.test(files[i]))
                    result.push(files[i])
            }
        }
        localImages = result
        revision += 1
    }

    function chooseImageDirectory() {
        imageFolderDialog.open()
    }

    function urlToPath(url) {
        return decodeURIComponent(String(url).replace(/^file:\/\//, ""))
    }

    function emptyMappingStatus() {
        return {
            configured: false,
            enabled: false,
            source: "",
            profileName: "",
            filePath: "",
            fileName: "",
            mappingName: "",
            modelType: "",
            displayName: "",
            available: false,
            error: ""
        }
    }

    function loadCurrentImageMapping(applyToPoints) {
        mappingRevision += 1
        if (!calibrationMgr || sourceImagePath === "") {
            mappingStatus = emptyMappingStatus()
            if (applyToPoints)
                reapplyCurrentImageMapping()
            return
        }
        var info = calibrationMgr.imageMapping(sourceImagePath) || ({})
        mappingStatus = ({
            configured: info.configured === true,
            enabled: info.enabled === true,
            source: String(info.source || ""),
            profileName: String(info.profileName || ""),
            filePath: String(info.filePath || ""),
            fileName: String(info.fileName || ""),
            mappingName: String(info.mappingName || ""),
            modelType: String(info.modelType || ""),
            displayName: String(info.displayName || ""),
            available: info.available === true,
            error: String(info.error || "")
        })
        if (applyToPoints)
            reapplyCurrentImageMapping()
    }

    function chooseMappingFile() {
        if (sourceImagePath === "")
            return
        mappingFileDialog.open()
    }

    function applyMappingFileUrl(url) {
        var path = urlToPath(url)
        if (path === "" || !calibrationMgr || sourceImagePath === "" || isMapping)
            return
        mappingActionError = ""
        var result = calibrationMgr.selectImageMappingFile(sourceImagePath, path)
        if (!result || result.ok !== true) {
            var message = result && result.error
                    ? String(result.error)
                    : (calibrationMgr.lastError || Language.text("映射文件加载失败"))
            loadCurrentImageMapping(false)
            mappingActionError = message
            statusText = message
            return
        }
        loadCurrentImageMapping(false)
        var mappedOk = reapplyCurrentImageMapping()
        statusText = mappedOk
                ? Language.text("已为当前图像启用映射文件")
                : mappingFailureMessage
    }

    function selectMappingProfile(name) {
        var target = String(name || "").trim()
        if (target === "" || !calibrationMgr || sourceImagePath === "" || isMapping)
            return
        mappingActionError = ""
        if (!calibrationMgr.selectImageMappingProfile(sourceImagePath, target)) {
            var message = calibrationMgr.lastError || Language.text("映射标定选择失败")
            loadCurrentImageMapping(false)
            mappingActionError = message
            statusText = message
            return
        }
        loadCurrentImageMapping(false)
        var mappedOk = reapplyCurrentImageMapping()
        statusText = mappedOk
                ? Language.text("已为当前图像启用映射标定")
                : mappingFailureMessage
    }

    function setCurrentImageMappingEnabled(enabled) {
        if (!calibrationMgr || sourceImagePath === "" || isMapping)
            return
        mappingActionError = ""
        if (!calibrationMgr.setImageMappingEnabled(sourceImagePath, enabled)) {
            var message = calibrationMgr.lastError || Language.text("切换映射失败")
            loadCurrentImageMapping(false)
            mappingActionError = message
            statusText = message
            return
        }
        loadCurrentImageMapping(false)
        var mappedOk = reapplyCurrentImageMapping()
        if (!mappedOk) {
            statusText = mappingFailureMessage
            return
        }
        statusText = enabled ? Language.text("已为当前图像启用映射")
                             : Language.text("已停用当前图像映射")
    }

    function reapplyCurrentImageMapping() {
        if (isMapping || !calibrationMgr || sourceImagePath === "") {
            mappingFailureCount = 0
            mappingFailureMessage = ""
            recomputeFit()
            return true
        }
        for (var i = 0; i < pointModel.count; ++i) {
            var item = pointModel.get(i)
            var rawX = Number(item.rawPx !== undefined ? item.rawPx : item.px)
            var rawY = Number(item.rawPy !== undefined ? item.rawPy : item.py)
            var pointImage = String(item.imagePath || "")
            var mappingPath = pointImage !== "" ? pointImage : sourceImagePath
            var mapped = calibrationMgr.mapImagePixel(mappingPath, rawX, rawY)
            if (mapped && mapped.ok === true) {
                pointModel.setProperty(i, "px", Number(mapped.x))
                pointModel.setProperty(i, "py", Number(mapped.y))
                pointModel.setProperty(i, "mappingError", "")
            } else {
                var message = mapped && mapped.error
                        ? String(mapped.error) : Language.text("像素映射失败")
                pointModel.setProperty(i, "mappingError", message)
            }
        }
        refreshMappingFailureState()
        return mappingFailureCount === 0
    }

    function refreshMappingFailureState() {
        var count = 0
        var message = ""
        for (var i = 0; i < pointModel.count; ++i) {
            var error = String(pointModel.get(i).mappingError || "")
            if (error !== "") {
                count += 1
                if (message === "")
                    message = error
            }
        }
        mappingFailureCount = count
        mappingFailureMessage = message
        recomputeFit()
    }

    function selectLocalImage(fileName) {
        var path = imageDirectory + "/" + fileName
        if (isMapping && localImageSlot === "target") {
            targetImageWidth = 0
            targetImageHeight = 0
            targetImagePath = path
            statusText = Language.text("图像已载入")
            return
        }
        sourceImageWidth = 0
        sourceImageHeight = 0
        sourceImagePath = path
        mappingActionError = ""
        loadCurrentImageMapping(false)
        reapplyCurrentImageMapping()
        statusText = currentMappingError !== ""
                ? currentMappingError
                : Language.text("图像已载入")
    }

    function mappedPixel(px, py) {
        if (isMapping || !calibrationMgr || sourceImagePath === "")
            return {ok: true, x: px, y: py, mapped: false, error: ""}
        var mapped = calibrationMgr.mapImagePixel(sourceImagePath, px, py)
        if (!mapped || mapped.ok !== true) {
            return {
                ok: false,
                x: px,
                y: py,
                mapped: false,
                error: mapped && mapped.error
                       ? String(mapped.error) : Language.text("像素映射失败")
            }
        }
        return {
            ok: true,
            x: Number(mapped.x),
            y: Number(mapped.y),
            mapped: mapped.mapped === true,
            error: ""
        }
    }

    function recomputeFit() {
        if (!calibrationMgr) {
            fitResult = ({})
            return
        }
        if (!isMapping && mappingFailureCount > 0) {
            fitResult = ({ok: false, error: mappingFailureMessage})
            return
        }
        fitResult = calibrationMgr.fitForMode(pointsArray(), calibrationType)
    }

    function appendOrUpdate(index, px, py, mx, my, mr, rawPx, rawPy, mappingError,
                            sourceImage, fromScript) {
        var sourceX = rawPx === undefined ? px : rawPx
        var sourceY = rawPy === undefined ? py : rawPy
        var pointError = mappingError === undefined ? "" : String(mappingError)
        var pointImage = sourceImage === undefined ? "" : String(sourceImage)
        var pointFromScript = fromScript === true
        if (index < pointModel.count) {
            pointModel.setProperty(index, "px", px)
            pointModel.setProperty(index, "py", py)
            pointModel.setProperty(index, "mx", mx)
            pointModel.setProperty(index, "my", my)
            pointModel.setProperty(index, "mr", mr)
            pointModel.setProperty(index, "rawPx", sourceX)
            pointModel.setProperty(index, "rawPy", sourceY)
            pointModel.setProperty(index, "mappingError", pointError)
            pointModel.setProperty(index, "imagePath", pointImage)
            pointModel.setProperty(index, "extracted", pointFromScript)
        } else {
            pointModel.append({px: px, py: py, mx: mx, my: my, mr: mr,
                               rawPx: sourceX, rawPy: sourceY,
                               mappingError: pointError,
                               imagePath: pointImage, extracted: pointFromScript})
        }
    }

    function addSourcePoint(px, py) {
        if (!isMapping) {
            var mapped = mappedPixel(px, py)
            if (!mapped.ok) {
                mappingActionError = mapped.error
                reapplyCurrentImageMapping()
                statusText = mapped.error
                return
            }
            appendOrUpdate(pointModel.count, mapped.x, mapped.y, 0.0, 0.0, 0.0,
                           px, py, "", sourceImagePath, false)
            refreshMappingFailureState()
            statusText = Language.text("已添加标定点")
            return
        }
        pendingSourceX = px
        pendingSourceY = py
        statusText = Language.text("源点已选，请在目标图上点击对应点")
    }

    function addTargetPoint(tx, ty) {
        if (pendingSourceX < 0 || pendingSourceY < 0) {
            statusText = Language.text("请先在源图上选点")
            return
        }
        appendOrUpdate(pointModel.count, pendingSourceX, pendingSourceY, tx, ty, 0.0,
                       pendingSourceX, pendingSourceY, "")
        pendingSourceX = -1
        pendingSourceY = -1
        recomputeFit()
        statusText = Language.text("已添加映射点")
    }

    function updatePoint(index, field, text) {
        const input = String(text).trim()
        const value = Number(input)
        if (input === "" || !isFinite(value) || index < 0 || index >= pointModel.count)
            return
        if (!isMapping && imageMappingEnabled && (field === "px" || field === "py"))
            return
        pointModel.setProperty(index, field, value)
        if (!isMapping && (field === "px" || field === "py"))
            pointModel.setProperty(index, field === "px" ? "rawPx" : "rawPy", value)
        recomputeFit()
    }

    function removePoint(index) {
        if (index < 0 || index >= pointModel.count)
            return
        pointModel.remove(index)
        refreshMappingFailureState()
    }

    function axisValue(positions, axisId) {
        if (!positions || axisId === "")
            return undefined
        if (positions[axisId] !== undefined)
            return Number(positions[axisId])
        return positions[axisId.toLowerCase()]
    }

    function initializeAxisMapping() {
        if (axisMappingInitialized || !motionManager)
            return
        resetAxisMappingDefaults()
    }

    function resetAxisMappingDefaults() {
        var ids = availableAxisIds
        xAxisId = ids.indexOf("X") >= 0 ? "X" : ""
        yAxisId = ids.indexOf("Y") >= 0 ? "Y" : ""
        rAxisId = ids.indexOf("R") >= 0 ? "R" : ""
        invertX = false
        invertY = false
        invertR = false
        axisMappingInitialized = true
    }

    function axisOptionIndex(axisId) {
        var target = String(axisId || "").trim().toUpperCase()
        for (var i = 0; i < axisOptions.length; ++i) {
            if (String(axisOptions[i].id).toUpperCase() === target)
                return i
        }
        return 0
    }

    function axisMappingConfiguration() {
        return {
            x: String(xAxisId || "").trim().toUpperCase(),
            y: String(yAxisId || "").trim().toUpperCase(),
            r: String(rAxisId || "").trim().toUpperCase(),
            invertX: invertX === true,
            invertY: invertY === true,
            invertR: invertR === true
        }
    }

    function applyAxisMapping(mapping, fallbackProfile) {
        var value = mapping && typeof mapping === "object" ? mapping : null
        var fallback = fallbackProfile && typeof fallbackProfile === "object"
                ? fallbackProfile : ({})
        if (value !== null
                || fallback.xAxisId !== undefined || fallback.yAxisId !== undefined
                || fallback.rAxisId !== undefined) {
            var source = value !== null ? value : fallback
            xAxisId = String(value !== null ? (source.x || "") : (source.xAxisId || ""))
                    .trim().toUpperCase()
            yAxisId = String(value !== null ? (source.y || "") : (source.yAxisId || ""))
                    .trim().toUpperCase()
            rAxisId = String(value !== null ? (source.r || "") : (source.rAxisId || ""))
                    .trim().toUpperCase()
            invertX = source.invertX === true
            invertY = source.invertY === true
            invertR = source.invertR === true
            axisMappingInitialized = true
        } else {
            resetAxisMappingDefaults()
        }
    }

    function applyAxisPositions(index, positions) {
        if (index < 0 || index >= pointModel.count)
            return
        var x = axisValue(positions, xAxisId)
        var y = axisValue(positions, yAxisId)
        var r = axisValue(positions, rAxisId)
        if (x !== undefined)
            pointModel.setProperty(index, "mx", (invertX ? -1 : 1) * x)
        if (y !== undefined)
            pointModel.setProperty(index, "my", (invertY ? -1 : 1) * y)
        if (r !== undefined)
            pointModel.setProperty(index, "mr", (invertR ? -1 : 1) * r)
        recomputeFit()
        statusText = Language.text("轴坐标已读取")
    }

    function readAxisToPoint(index) {
        if (!motionManager || isMapping)
            return
        pendingAxisPoint = index
        if (!motionManager.readPositions()) {
            pendingAxisPoint = -1
            statusText = Language.text("读取轴坐标失败：") + (motionManager.lastError || "")
            return
        }
        statusText = Language.text("正在读取轴坐标…")
    }

    function captureImage(side) {
        var camera = side === "target" ? targetCamera : sourceCamera
        if (!cameraMgr || camera === "") {
            statusText = Language.text("未选择相机")
            return
        }
        pendingCaptureCamera = camera
        busy = true
        busySide = side
        statusText = Language.text("正在采集图像…")
        cameraMgr.captureCamera(camera)
    }

    function runFeatureScript(side) {
        var path = side === "target" ? targetImagePath : sourceImagePath
        if (!calibrationMgr || path === "") {
            statusText = Language.text("请先采集对应图像")
            return
        }
        if (busy)
            return
        busy = true
        featureScriptSide = side
        featureRequestId = Number(calibrationMgr.runFeatureScriptAsync(path, featureScript))
        statusText = Language.text("正在提取特征点…")
    }

    function applyFeaturePoints(side, points) {
        if (isMapping) {
            if (side === "source") {
                pointModel.clear()
                for (var i = 0; i < points.length; ++i)
                    appendOrUpdate(i, points[i].x, points[i].y, 0.0, 0.0, 0.0,
                                   points[i].x, points[i].y)
            } else {
                for (var j = 0; j < points.length; ++j) {
                    if (j < pointModel.count) {
                        pointModel.setProperty(j, "mx", points[j].x)
                        pointModel.setProperty(j, "my", points[j].y)
                    }
                }
            }
        } else {
            var currentImage = String(sourceImagePath || "")
            var existing = []
            for (var r = 0; r < pointModel.count; ++r) {
                var row = pointModel.get(r)
                if (row.extracted === true
                        && String(row.imagePath || "") === currentImage)
                    existing.push(r)
            }
            for (var k = 0; k < points.length; ++k) {
                var mapped = root.mappedPixel(points[k].x, points[k].y)
                var mappingError = mapped.ok ? "" : mapped.error
                if (k < existing.length) {
                    var index = existing[k]
                    if (mapped.ok) {
                        pointModel.setProperty(index, "px", mapped.x)
                        pointModel.setProperty(index, "py", mapped.y)
                    }
                    pointModel.setProperty(index, "rawPx", points[k].x)
                    pointModel.setProperty(index, "rawPy", points[k].y)
                    pointModel.setProperty(index, "mappingError", mappingError)
                } else {
                    pointModel.append({px: mapped.ok ? mapped.x : points[k].x,
                                       py: mapped.ok ? mapped.y : points[k].y,
                                       mx: 0.0, my: 0.0, mr: 0.0,
                                       rawPx: points[k].x, rawPy: points[k].y,
                                       mappingError: mappingError,
                                       imagePath: currentImage, extracted: true})
                }
            }
            for (var extra = existing.length - 1; extra >= points.length; --extra)
                pointModel.remove(existing[extra])
        }
        refreshMappingFailureState()
        if (mappingFailureCount > 0) {
            statusText = mappingFailureMessage
        } else {
            statusText = Language.text("脚本提取到") + " " + points.length + " "
                    + Language.text("个特征点")
        }
    }

    function numericTextValue(text) {
        var raw = String(text === undefined || text === null ? "" : text).trim()
        if (raw === "")
            return NaN
        var value = Number(raw)
        return isFinite(value) ? value : NaN
    }

    function deviceBindingInputsValid() {
        var width = numericTextValue(deviceImageWidthText)
        var height = numericTextValue(deviceImageHeightText)
        if (isNaN(width) && deviceImageWidthText.trim() === "")
            width = sourceImageWidth
        if (isNaN(height) && deviceImageHeightText.trim() === "")
            height = sourceImageHeight
        if (!isFinite(width) || !isFinite(height) || width <= 0 || height <= 0
                || Math.floor(width) !== width || Math.floor(height) !== height)
            return false

        var roiTouched = deviceRoiXText.trim() !== ""
                || deviceRoiYText.trim() !== ""
                || deviceRoiWidthText.trim() !== ""
                || deviceRoiHeightText.trim() !== ""
        if (!roiTouched)
            return true
        var values = [
            numericTextValue(deviceRoiXText === "" ? "0" : deviceRoiXText),
            numericTextValue(deviceRoiYText === "" ? "0" : deviceRoiYText),
            numericTextValue(deviceRoiWidthText),
            numericTextValue(deviceRoiHeightText)
        ]
        for (var i = 0; i < values.length; ++i) {
            if (!isFinite(values[i]) || values[i] < 0)
                return false
        }
        return values[2] > 0 && values[3] > 0
    }

    function deviceStateMap() {
        var width = numericTextValue(deviceImageWidthText)
        var height = numericTextValue(deviceImageHeightText)
        if (isNaN(width))
            width = sourceImageWidth
        if (isNaN(height))
            height = sourceImageHeight
        var state = {
            cameraName: sourceCamera,
            imageWidth: Math.max(0, Math.round(width)),
            imageHeight: Math.max(0, Math.round(height))
        }
        var deviceId = deviceIdText.trim()
        if (deviceId !== "")
            state.deviceId = deviceId
        var serial = deviceSerialText.trim()
        if (serial !== "")
            state.serialNumber = serial
        var roiTouched = deviceRoiXText.trim() !== ""
                || deviceRoiYText.trim() !== ""
                || deviceRoiWidthText.trim() !== ""
                || deviceRoiHeightText.trim() !== ""
        if (roiTouched) {
            state.roi = {
                x: numericTextValue(deviceRoiXText === "" ? "0" : deviceRoiXText),
                y: numericTextValue(deviceRoiYText === "" ? "0" : deviceRoiYText),
                width: numericTextValue(deviceRoiWidthText),
                height: numericTextValue(deviceRoiHeightText)
            }
        }
        return state
    }

    function applyDeviceStateToEditor(state) {
        var value = state && typeof state === "object" ? state : ({})
        deviceIdText = String(value.deviceId || "")
        deviceSerialText = String(value.serialNumber || "")
        var width = Number(value.imageWidth || 0)
        var height = Number(value.imageHeight || 0)
        deviceImageWidthText = width > 0 ? String(width) : ""
        deviceImageHeightText = height > 0 ? String(height) : ""
        var roi = value.roi && typeof value.roi === "object" ? value.roi : null
        deviceRoiXText = roi !== null && roi.x !== undefined ? String(Number(roi.x)) : ""
        deviceRoiYText = roi !== null && roi.y !== undefined ? String(Number(roi.y)) : ""
        deviceRoiWidthText = roi !== null && roi.width !== undefined
                ? String(Number(roi.width)) : ""
        deviceRoiHeightText = roi !== null && roi.height !== undefined
                ? String(Number(roi.height)) : ""
        deviceBindingDirty = false
    }

    function applyProfileDeviceState(profile) {
        var item = profile && typeof profile === "object" ? profile : ({})
        var camera = String(item.cameraName || sourceCamera)
        var reported = calibrationMgr && calibrationMgr.deviceStates
                ? calibrationMgr.deviceStates[camera] : undefined
        var baseline = item.deviceState && typeof item.deviceState === "object"
                ? item.deviceState : ({})
        var state = reported && typeof reported === "object"
                && Object.keys(reported).length > 0 ? reported : baseline
        applyDeviceStateToEditor(state)
        if (deviceImageWidthText === "" && Number(item.imageWidth || 0) > 0)
            deviceImageWidthText = String(Number(item.imageWidth))
        if (deviceImageHeightText === "" && Number(item.imageHeight || 0) > 0)
            deviceImageHeightText = String(Number(item.imageHeight))
        if (deviceImageWidthText === "" && sourceImageWidth > 0)
            deviceImageWidthText = String(sourceImageWidth)
        if (deviceImageHeightText === "" && sourceImageHeight > 0)
            deviceImageHeightText = String(sourceImageHeight)
    }

    function loadReportedDeviceStateForCamera(cameraName) {
        if (deviceBindingDirty || !calibrationMgr || !calibrationMgr.deviceStates)
            return false
        var camera = String(cameraName || "")
        if (camera === "")
            return false
        var state = calibrationMgr.deviceStates[camera]
        if (!state || typeof state !== "object"
                || Object.keys(state).length === 0)
            return false
        applyDeviceStateToEditor(state)
        return true
    }

    function fillResolutionFromImage() {
        if (deviceBindingDirty)
            return
        if (deviceImageWidthText === "" && sourceImageWidth > 0)
            deviceImageWidthText = String(sourceImageWidth)
        if (deviceImageHeightText === "" && sourceImageHeight > 0)
            deviceImageHeightText = String(sourceImageHeight)
    }

    function fallbackDeviceValidation() {
        var info = profileInfo(profileName.trim())
        var exists = info && info.name !== undefined
        var status = exists
                ? String(info.verificationStatus || "unverified") : "missing"
        return {
            ok: exists && status !== "stale",
            matchesDevice: exists && status !== "stale",
            productionReady: exists && status === "verified",
            status: status,
            profileName: profileName.trim(),
            profileVersion: Number(info ? info.version || 0 : 0),
            deviceFingerprint: String(info ? info.deviceFingerprint || "" : ""),
            calibrationVersion: String(info ? info.calibrationVersion || "" : ""),
            blockers: exists ? [] : [{
                code: "calibration.missing",
                message: Language.text("未找到当前标定方案")
            }],
            warnings: []
        }
    }

    function refreshVerificationHistory() {
        verificationRevision += 1
        var rows = []
        if (calibrationMgr && profileName.trim() !== "") {
            if (typeof calibrationMgr.verificationHistory === "function") {
                rows = calibrationMgr.verificationHistory(profileName.trim()) || []
            } else if (calibrationMgr.verificationRecords) {
                var records = calibrationMgr.verificationRecords || []
                for (var i = 0; i < records.length; ++i) {
                    var record = records[i] || {}
                    if (String(record.profileName || "") === profileName.trim())
                        rows.push(record)
                }
            }
        }
        verificationHistoryRows = rows
    }

    function refreshDeviceValidation(persistCameraState) {
        if (!calibrationMgr || profileName.trim() === "") {
            deviceValidation = ({})
            refreshVerificationHistory()
            return false
        }
        var validState = deviceBindingInputsValid()
        var state = validState ? deviceStateMap() : null
        if (persistCameraState && validState && sourceCamera !== ""
                && typeof calibrationMgr.updateCameraDeviceState === "function")
            calibrationMgr.updateCameraDeviceState(sourceCamera, state)
        if (validState && typeof calibrationMgr.validateProfileForDevice === "function") {
            deviceValidation = calibrationMgr.validateProfileForDevice(
                        profileName.trim(), state) || ({})
        } else {
            deviceValidation = fallbackDeviceValidation()
        }
        if (persistCameraState && validState)
            deviceBindingDirty = false
        refreshVerificationHistory()
        return deviceValidation.ok === true
    }

    function validateDeviceBinding() {
        if (!profileExists) {
            statusText = Language.text("请先保存或载入标定方案")
            return false
        }
        if (!deviceBindingInputsValid()) {
            statusText = Language.text("设备绑定参数无效，请检查分辨率与 ROI")
            return false
        }
        var matched = refreshDeviceValidation(true)
        if (!matched) {
            statusText = deviceValidationBlockers.length > 0
                    ? String(deviceValidationBlockers[0].message || "")
                    : Language.text("设备状态与标定方案不一致")
        } else if (productionReady) {
            statusText = Language.text("设备匹配且已完成独立样本核验")
        } else {
            statusText = Language.text("设备匹配，仍需记录独立样本核验")
        }
        return matched
    }

    function recordSampleVerification() {
        if (!calibrationMgr || !profileExists) {
            statusText = Language.text("请先保存或载入标定方案")
            return false
        }
        if (!deviceBindingInputsValid()) {
            statusText = Language.text("设备绑定参数无效，请检查分辨率与 ROI")
            return false
        }
        if (!verificationInputValid) {
            statusText = Language.text("核验误差必须是非负有限数值")
            return false
        }
        if (verificationOperatorText.trim() === "") {
            statusText = Language.text("请填写核验操作员")
            return false
        }
        if (typeof calibrationMgr.recordProfileVerification !== "function") {
            statusText = Language.text("当前标定管理器不支持样本核验")
            return false
        }
        var result = calibrationMgr.recordProfileVerification(
                    profileName.trim(), Number(verificationErrorText),
                    verificationAccepted, verificationOperatorText,
                    verificationNoteText, deviceStateMap()) || ({})
        if (result.ok !== true) {
            if (result.validation)
                deviceValidation = result.validation
            refreshVerificationHistory()
            statusText = result.error || calibrationMgr.lastError
                    || Language.text("样本核验记录失败")
            return false
        }
        deviceValidation = result.validation || deviceValidation
        if (result.validation)
            deviceBindingDirty = false
        verificationNoteText = ""
        revision += 1
        refreshVerificationHistory()
        statusText = result.accepted === true && result.productionReady === true
                ? Language.text("独立样本核验通过，当前方案可投入生产")
                : result.accepted === true
                  ? Language.text("核验已记录，但当前方案仍未满足生产条件")
                  : Language.text("核验失败记录已保存")
        return true
    }

    function saveCalibration() {
        if (!calibrationMgr)
            return false
        if (pointModel.count < requiredPoints) {
            statusText = Language.text("标定点数量不足")
            return false
        }
        if (sourceCamera === "") {
            statusText = Language.text("未选择相机")
            return false
        }
        if (activeMappingError) {
            statusText = mappingFailureMessage !== ""
                    ? mappingFailureMessage
                    : Language.text("当前图像映射失败，请先修复映射配置")
            return false
        }
        var saved = false
        var supportsDeviceBinding =
                typeof calibrationMgr.saveProfileForDevice === "function"
        if (supportsDeviceBinding) {
            if (!deviceBindingInputsValid()) {
                statusText = Language.text("设备绑定参数无效，请检查分辨率与 ROI")
                return false
            }
            var deviceState = deviceStateMap()
            saved = calibrationMgr.saveProfileForDevice(
                        profileName.trim(), sourceCamera, pointsArray(),
                        Number(deviceState.imageWidth),
                        Number(deviceState.imageHeight),
                        deviceState, calibrationType, axisMappingConfiguration())
        } else if (typeof calibrationMgr.saveProfileForModeWithMapping === "function") {
            saved = calibrationMgr.saveProfileForModeWithMapping(
                        profileName, sourceCamera, pointsArray(),
                        sourceImageWidth, sourceImageHeight, calibrationType,
                        axisMappingConfiguration())
        } else {
            saved = calibrationMgr.saveProfileForMode(
                        profileName, sourceCamera, pointsArray(),
                        sourceImageWidth, sourceImageHeight, calibrationType)
        }
        if (saved) {
            profileName = profileName.trim()
            profileNameUserModified = true
            revision += 1
            if (supportsDeviceBinding) {
                deviceBindingDirty = false
                refreshDeviceValidation(false)
            }
            statusText = Language.text("标定已保存")
            return true
        } else {
            statusText = calibrationMgr.lastError
            return false
        }
    }

    function handleProfileEdit(value) {
        var next = String(value === undefined || value === null ? "" : value)
        if (next === root.profileName)
            return
        root.profileName = next
        root.profileNameUserModified = true
    }

    function selectProfile(name) {
        root.profileName = String(name === undefined || name === null ? "" : name)
        root.profileNameUserModified = true
    }

    function loadProfileByName() {
        if (!calibrationMgr)
            return false
        var name = profileName.trim()
        if (name === "" || profileNames.indexOf(name) < 0) {
            statusText = Language.text("没有同名标定")
            return false
        }
        var wasActive = calibrationMgr.activeProfile === name
        if (calibrationMgr.setActiveProfile(name)) {
            profileName = name
            profileNameUserModified = true
            revision += 1
            if (wasActive)
                applyProfileToEditor(calibrationMgr.profile(name))
            statusText = Language.text("标定已载入")
            return true
        } else {
            statusText = calibrationMgr.lastError
            return false
        }
    }

    function applyProfileToEditor(p) {
        if (!p || p.name === undefined)
            return
        profileName = String(p.name)
        profileNameUserModified = true
        sourceCamera = String(p.cameraName || sourceCamera)
        calibrationType = String(p.calibrationType || "affine9")
        applyProfileDeviceState(p)
        applyAxisMapping(p.axisMapping, p)
        var savedPoints = p.points || []
        pointModel.clear()
        for (var i = 0; i < savedPoints.length; ++i) {
            var item = savedPoints[i]
            pointModel.append({px: Number(item.pixelX || item.px || 0),
                               py: Number(item.pixelY || item.py || 0),
                               mx: Number(item.machineX || item.mx || 0),
                               my: Number(item.machineY || item.my || 0),
                               mr: Number(item.machineR || item.mr || 0),
                               rawPx: Number(item.rawPixelX !== undefined ? item.rawPixelX
                                             : (item.rawPx !== undefined ? item.rawPx
                                                : (item.pixelX || item.px || 0))),
                               rawPy: Number(item.rawPixelY !== undefined ? item.rawPixelY
                                             : (item.rawPy !== undefined ? item.rawPy
                                                : (item.pixelY || item.py || 0))),
                               mappingError: "", imagePath: "", extracted: false})
        }
        loadCurrentImageMapping(false)
        reapplyCurrentImageMapping()
        refreshDeviceValidation(false)
    }

    function profileInfo(name) {
        revision
        var profiles = calibrationMgr ? calibrationMgr.profiles : []
        for (var i = 0; i < profiles.length; ++i) {
            if (String(profiles[i].name || "") === String(name || ""))
                return profiles[i] || ({})
        }
        return ({})
    }

    function calibrationTypeLabel(type) {
        var key = String(type || "")
        if (key === "affine9")
            return Language.text("9 点")
        if (key === "rotation12")
            return Language.text("12 点")
        if (key === "mapping")
            return Language.text("映射")
        return key
    }

    function profileUpdatedText(value) {
        if (value === undefined || value === null || String(value).trim() === "")
            return ""
        var parsed = typeof value === "number" ? new Date(value) : new Date(String(value))
        if (isNaN(parsed.getTime()))
            return String(value)
        return Qt.formatDateTime(parsed, "yyyy-MM-dd HH:mm")
    }

    function profileMeta(name) {
        var info = profileInfo(name)
        if (!info || info.name === undefined)
            return ""
        var parts = []
        var camera = String(info.cameraName || "")
        if (camera !== "")
            parts.push(camera)
        var rawType = String(info.calibrationType || "")
        if (rawType !== "")
            parts.push(calibrationTypeLabel(rawType))
        if (info.residualRms !== undefined && info.residualRms !== null
                && isFinite(Number(info.residualRms)))
            parts.push("RMS " + Number(info.residualRms).toFixed(3))
        var updatedAt = profileUpdatedText(info.updatedAt)
        if (updatedAt !== "")
            parts.push(Language.text("更新于") + " " + updatedAt)
        return parts.join(" · ")
    }

    function deleteCalibration() {
        if (!calibrationMgr)
            return false
        var name = profileName.trim()
        if (name === "" || profileNames.indexOf(name) < 0) {
            statusText = Language.text("没有同名标定")
            return false
        }
        if (calibrationMgr.removeProfile(name)) {
            revision += 1
            deviceValidation = ({})
            verificationHistoryRows = []
            deviceBindingDirty = false
            statusText = Language.text("标定已删除")
            return true
        } else {
            statusText = calibrationMgr.lastError
            return false
        }
    }

    function requestDeleteCalibration() {
        if (!profileExists)
            return false
        deleteConfirm.open()
        return true
    }

    function confirmDeleteCalibration() {
        deleteConfirm.close()
        return deleteCalibration()
    }

    function cancelDeleteCalibration() {
        deleteConfirm.close()
    }

    function imageSource(path) {
        if (path === "")
            return ""
        var absolute = path.startsWith("/") ? path : "/" + path
        // 目录/文件名可能含空格或中文，交给 encodeURI 转义，保留路径分隔符
        return "file://" + encodeURI(absolute)
    }

    function activePaneZoom(side) {
        return side === "target" ? targetZoom : sourceZoom
    }

    function applyPaneZoom(side, zoom, panX, panY) {
        if (side === "target") {
            targetZoom = zoom
            targetPanX = panX
            targetPanY = panY
        } else {
            sourceZoom = zoom
            sourcePanX = panX
            sourcePanY = panY
        }
    }

    function clampImageZoom(value) {
        return Math.max(imageMinZoom, Math.min(imageMaxZoom, Number(value) || 1.0))
    }

    // 把平移限制在图像仍覆盖视口的位置；某方向放大后仍小于视口时固定居中
    function clampPanePan(pane, iw, ih, zoom, panX, panY) {
        if (iw <= 0 || ih <= 0 || pane.width <= 0 || pane.height <= 0)
            return { x: 0, y: 0 }
        var scale = Math.min(pane.width / iw, pane.height / ih)
        var baseX = (pane.width - iw * scale) / 2
        var baseY = (pane.height - ih * scale) / 2
        var minX = pane.width - (baseX + iw * scale) * zoom
        var maxX = -baseX * zoom
        if (minX > maxX)
            minX = maxX = (minX + maxX) / 2
        var minY = pane.height - (baseY + ih * scale) * zoom
        var maxY = -baseY * zoom
        if (minY > maxY)
            minY = maxY = (minY + maxY) / 2
        return {
            x: Math.max(minX, Math.min(maxX, panX)),
            y: Math.max(minY, Math.min(maxY, panY))
        }
    }

    function zoomPaneTo(side, pane, iw, ih, value, anchorX, anchorY) {
        var previous = activePaneZoom(side)
        var target = clampImageZoom(value)
        if (Math.abs(target - previous) < 0.001)
            return
        if (target <= imageMinZoom + 0.001) {
            applyPaneZoom(side, target, 0, 0)
            return
        }
        var ax = anchorX === undefined ? pane.width / 2 : Number(anchorX)
        var ay = anchorY === undefined ? pane.height / 2 : Number(anchorY)
        var ratio = target / previous
        var oldX = side === "target" ? targetPanX : sourcePanX
        var oldY = side === "target" ? targetPanY : sourcePanY
        var next = clampPanePan(pane, iw, ih, target,
                                ax - (ax - oldX) * ratio,
                                ay - (ay - oldY) * ratio)
        applyPaneZoom(side, target, next.x, next.y)
    }

    function zoomPaneBy(side, pane, iw, ih, factor, anchorX, anchorY) {
        zoomPaneTo(side, pane, iw, ih, activePaneZoom(side) * Number(factor),
                   anchorX, anchorY)
    }

    function panPaneBy(side, pane, iw, ih, dx, dy) {
        var zoom = activePaneZoom(side)
        if (zoom <= 1.001 || iw <= 0 || ih <= 0)
            return
        var oldX = side === "target" ? targetPanX : sourcePanX
        var oldY = side === "target" ? targetPanY : sourcePanY
        var next = clampPanePan(pane, iw, ih, zoom, oldX + dx, oldY + dy)
        applyPaneZoom(side, zoom, next.x, next.y)
    }

    function resetPaneZoom(side) {
        applyPaneZoom(side, 1.0, 0, 0)
    }

    // 面板尺寸变化后把已有平移重新收进合法范围，避免图像被拖出视口
    function reclampPaneView(side, pane, iw, ih) {
        var zoom = activePaneZoom(side)
        if (zoom <= 1.001 || iw <= 0 || ih <= 0 || pane.width <= 0 || pane.height <= 0)
            return
        var x = side === "target" ? targetPanX : sourcePanX
        var y = side === "target" ? targetPanY : sourcePanY
        var next = clampPanePan(pane, iw, ih, zoom, x, y)
        if (Math.abs(next.x - x) > 0.01 || Math.abs(next.y - y) > 0.01)
            applyPaneZoom(side, zoom, next.x, next.y)
    }

    // 屏幕坐标 = 平移 + (适应窗口后的基准坐标) × 缩放倍率
    function pointScreenX(pane, iw, ih, px, zoom, offsetX) {
        if (iw <= 0 || ih <= 0 || pane.width <= 0 || pane.height <= 0)
            return 0
        var scale = Math.min(pane.width / iw, pane.height / ih)
        var base = (pane.width - iw * scale) / 2 + px * scale
        return (offsetX === undefined ? 0 : offsetX)
                + base * (zoom === undefined ? 1 : zoom)
    }

    function pointScreenY(pane, iw, ih, py, zoom, offsetY) {
        if (iw <= 0 || ih <= 0 || pane.width <= 0 || pane.height <= 0)
            return 0
        var scale = Math.min(pane.width / iw, pane.height / ih)
        var base = (pane.height - ih * scale) / 2 + py * scale
        return (offsetY === undefined ? 0 : offsetY)
                + base * (zoom === undefined ? 1 : zoom)
    }

    function pixelFromScreenX(pane, iw, ih, x, zoom, offsetX) {
        if (iw <= 0 || ih <= 0 || pane.width <= 0 || pane.height <= 0)
            return -1
        var scale = Math.min(pane.width / iw, pane.height / ih)
        if (scale <= 0)
            return -1
        var base = (x - (offsetX === undefined ? 0 : offsetX))
                / (zoom === undefined ? 1 : zoom)
        return (base - (pane.width - iw * scale) / 2) / scale
    }

    function pixelFromScreenY(pane, iw, ih, y, zoom, offsetY) {
        if (iw <= 0 || ih <= 0 || pane.width <= 0 || pane.height <= 0)
            return -1
        var scale = Math.min(pane.width / iw, pane.height / ih)
        if (scale <= 0)
            return -1
        var base = (y - (offsetY === undefined ? 0 : offsetY))
                / (zoom === undefined ? 1 : zoom)
        return (base - (pane.height - ih * scale) / 2) / scale
    }

    ListModel { id: pointModel }

    Timer {
        // 相机采集或脚本执行的完成信号丢失时，避免页面永久停留在 busy
        interval: 15000
        running: root.busy
        onTriggered: {
            root.busy = false
            root.busySide = ""
            root.pendingCaptureCamera = ""
            root.statusText = Language.text("操作超时")
        }
    }

    FolderDialog {
        id: imageFolderDialog
        title: Language.text("选择图片目录")
        onAccepted: {
            var path = root.urlToPath(selectedFolder)
            if (path === "")
                return
            root.imageDirectory = path
            FileConfig.saveSetting("calibration.imageDir", path)
            root.refreshLocalImages()
            root.statusText = Language.text("已载入") + " " + root.localImages.length
                    + " " + Language.text("张图片")
        }
    }

    FileDialog {
        id: mappingFileDialog
        title: Language.text("选择映射标定文件")
        nameFilters: [
            Language.text("映射标定文件") + " (*.json)",
            Language.text("所有文件") + " (*)"
        ]
        onAccepted: root.applyMappingFileUrl(selectedFile)
    }

    ScriptActionDialog {
        id: featureScriptDialog
        cameraManager: root.cameraMgr
        onAcceptedText: function(text) {
            root.featureScript = text
        }
    }

    Connections {
        target: Language
        function onLanguageRevisionChanged() {
            if (!root.profileNameUserModified)
                root.profileName = root.defaultProfileName
        }
    }

    Connections {
        target: root
        function onProfileNameChanged() {
            profileSelector.syncFromProfileName()
        }
    }

    Popup {
        id: modeSwitchConfirm
        objectName: "calibrationModeSwitchConfirm"

        anchors.centerIn: Overlay.overlay
        width: 380
        modal: true
        closePolicy: Popup.CloseOnEscape
        padding: 20
        onClosed: root.pendingModeIndex = -1

        FluentPopupTransition {
            id: modeSwitchPopupTransition
            target: modeSwitchConfirm
            riseDistance: 12
        }
        enter: modeSwitchPopupTransition.enterTransition
        exit: modeSwitchPopupTransition.exitTransition

        contentItem: ColumnLayout {
            spacing: 12
            Label {
                Layout.fillWidth: true
                text: Language.text("切换标定模式？")
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.weight: Font.DemiBold
                wrapMode: Text.Wrap
            }
            Label {
                Layout.fillWidth: true
                text: Language.text("切换后将清空当前模式的标定点与拟合结果。")
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                wrapMode: Text.Wrap
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                FluentButton {
                    objectName: "calibrationModeSwitchCancelButton"
                    label: Language.text("取消")
                    onClicked: root.cancelModeSwitch()
                }
                FluentButton {
                    objectName: "calibrationModeSwitchConfirmButton"
                    label: Language.text("切换")
                    kind: "primary"
                    onClicked: root.confirmModeSwitch()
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
                target: modeSwitchConfirm
            }
        }
    }

    Popup {
        id: deleteConfirm
        objectName: "calibrationDeleteConfirm"

        anchors.centerIn: Overlay.overlay
        width: 360
        modal: true
        closePolicy: Popup.CloseOnEscape
        padding: 20

        // 统一浮层过渡：淡入 + 上浮 + 轻微放大
        FluentPopupTransition {
            id: popupTransition
            target: deleteConfirm
            riseDistance: 12
        }
        enter: popupTransition.enterTransition
        exit: popupTransition.exitTransition

        contentItem: ColumnLayout {
            spacing: 12
            Label {
                Layout.fillWidth: true
                text: Language.text("确定删除标定？") + " " + root.profileName.trim()
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.weight: Font.DemiBold
                wrapMode: Text.Wrap
            }
            Label {
                Layout.fillWidth: true
                text: Language.text("删除后该标定的点位与系数不可恢复。")
                color: Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                wrapMode: Text.Wrap
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                FluentButton {
                    objectName: "calibrationDeleteCancelButton"
                    label: Language.text("取消")
                    onClicked: deleteConfirm.close()
                }
                FluentButton {
                    objectName: "calibrationDeleteConfirmButton"
                    label: Language.text("删除")
                    kind: "danger"
                    onClicked: root.confirmDeleteCalibration()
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

    Connections {
        target: root.cameraMgr
        function onCamerasChanged() {
            root.revision += 1
            if (root.sourceCamera === "" && root.cameraNames.length > 0)
                root.sourceCamera = root.cameraNames[0]
            if (root.targetCamera === "" && root.cameraNames.length > 0)
                root.targetCamera = root.cameraNames[0]
        }
        function onCameraCaptureFinished(name, path, error) {
            if (!root.busy || root.busySide === ""
                    || name !== root.pendingCaptureCamera)
                return
            root.busy = false
            root.pendingCaptureCamera = ""
            if (error !== "") {
                root.busySide = ""
                root.statusText = error
                return
            }
            if (root.busySide === "target") {
                root.targetImageWidth = 0
                root.targetImageHeight = 0
                root.targetImagePath = path
            } else {
                root.sourceImageWidth = 0
                root.sourceImageHeight = 0
                root.sourceImagePath = path
                if (!root.isMapping) {
                    root.mappingActionError = ""
                    root.loadCurrentImageMapping(false)
                    root.reapplyCurrentImageMapping()
                }
            }
            root.busySide = ""
            root.statusText = root.currentMappingError !== ""
                    ? root.currentMappingError
                    : Language.text("图像已采集")
        }
    }

    Connections {
        target: root.motionManager
        function onPositionsRead(ok, message, positions) {
            if (root.pendingAxisPoint < 0)
                return
            var index = root.pendingAxisPoint
            root.pendingAxisPoint = -1
            if (!ok) {
                root.statusText = Language.text("读取轴坐标失败：") + message
                return
            }
            root.applyAxisPositions(index, positions)
        }
    }

    Connections {
        target: root.calibrationMgr
        function onProfilesChanged() {
            root.revision += 1
            if (!root.isMapping)
                root.loadCurrentImageMapping(true)
            root.refreshDeviceValidation(false)
        }
        function onImageMappingsChanged() {
            if (!root.isMapping)
                root.loadCurrentImageMapping(true)
        }
        function onDeviceStatesChanged() {
            if (!root.deviceBindingDirty)
                root.loadReportedDeviceStateForCamera(root.sourceCamera)
            root.refreshDeviceValidation(false)
        }
        function onFeatureScriptFinished(requestId, ok, error, points) {
            if (Number(requestId) !== root.featureRequestId)
                return
            root.busy = false
            root.busySide = ""
            if (!ok) {
                root.statusText = error
                return
            }
            root.applyFeaturePoints(root.featureScriptSide, points || [])
        }
        function onActiveProfileChanged() {
            root.revision += 1
            if (!root.calibrationMgr || root.calibrationMgr.activeProfile === "")
                return
            var p = root.calibrationMgr.profile(root.calibrationMgr.activeProfile)
            if (!p || p.name === undefined)
                return
            root.applyProfileToEditor(p)
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 20
        anchors.rightMargin: 20
        anchors.topMargin: 16
        anchors.bottomMargin: 12
        spacing: 10

        FluentPageHeader {
            title: Language.text("平面标定")
            section: Language.text("设备")
            subtitle: root.headerSummary
            iconName: "calibration"
            badgeTone: root.headerBadgeTone

            Rectangle {
                Layout.preferredHeight: 36
                Layout.preferredWidth: modeSegRow.implicitWidth + 6
                radius: Theme.controlRadius
                color: Theme.surface
                border.width: 1
                border.color: Theme.border

                RowLayout {
                    id: modeSegRow
                    anchors.centerIn: parent
                    spacing: 2

                    Repeater {
                        model: root.modeShortLabels
                        delegate: FluentButton {
                            required property string modelData
                            required property int index

                            compact: true
                            kind: "subtle"
                            selected: root.modeKeys[index] === root.calibrationType
                            label: modelData
                            onClicked: root.setMode(index)
                        }
                    }
                }
            }

            FluentStatusPill {
                status: root.headerStatusState
                text: root.headerStatusText
            }
        }

        GridLayout {
            id: calibrationGrid
            Layout.fillWidth: true
            Layout.fillHeight: true
            columns: root.isMapping ? 2 : 3
            rows: root.isMapping ? 2 : 1
            columnSpacing: 10
            rowSpacing: 10

            Rectangle {
                objectName: "calibrationConfigCard"
                Layout.row: 0
                Layout.column: 0
                Layout.rowSpan: root.isMapping ? 2 : 1
                Layout.columnSpan: 1
                Layout.preferredWidth: Math.max(218, Math.min(252, root.width * 0.2))
                Layout.minimumWidth: 214
                Layout.maximumWidth: 260
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    FluentPanelHeader {
                        title: Language.text("标定配置")
                    }

                    FluentDetailSection {
                        title: Language.text("本地图片")
                        tagText: root.localImages.length > 0 ? String(root.localImages.length) : ""
                        contentSpacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            FluentButton {
                                Layout.fillWidth: true
                                compact: true
                                iconName: "folder"
                                label: Language.text("选择目录")
                                onClicked: root.chooseImageDirectory()
                            }
                            FluentButton {
                                compact: true
                                kind: "subtle"
                                iconName: "refresh"
                                Accessible.name: Language.text("刷新")
                                ToolTip.visible: hovered
                                ToolTip.delay: 450
                                ToolTip.text: Language.text("刷新")
                                onClicked: root.refreshLocalImages()
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            visible: root.imageDirectory !== ""
                            text: root.imageDirectory
                            color: Theme.textMuted
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                            elide: Text.ElideMiddle

                            ToolTip.visible: directoryHover.hovered
                            ToolTip.delay: 450
                            ToolTip.text: root.imageDirectory
                            HoverHandler { id: directoryHover }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            visible: root.isMapping
                            radius: Theme.controlRadius
                            color: Theme.surface
                            border.width: 1
                            border.color: Theme.border

                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 2
                                spacing: 2
                                FluentButton {
                                    Layout.fillWidth: true
                                    compact: true
                                    kind: "subtle"
                                    selected: root.localImageSlot === "source"
                                    label: Language.text("源图")
                                    onClicked: root.localImageSlot = "source"
                                }
                                FluentButton {
                                    Layout.fillWidth: true
                                    compact: true
                                    kind: "subtle"
                                    selected: root.localImageSlot === "target"
                                    label: Language.text("目标图")
                                    onClicked: root.localImageSlot = "target"
                                }
                            }
                        }

                        ListView {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 112
                            visible: root.localImages.length > 0
                            clip: true
                            spacing: 2
                            model: root.localImages
                            ScrollBar.vertical: FluentScrollBar { }

                            delegate: FluentListItem {
                                id: imageRow
                                required property string modelData
                                readonly property string fullPath: root.imageDirectory + "/" + imageRow.modelData
                                readonly property bool current: root.isMapping
                                                                 && root.localImageSlot === "target"
                                                                 ? fullPath === root.targetImagePath
                                                                 : fullPath === root.sourceImagePath

                                width: Math.max(0, ListView.view.width - 8)
                                compact: true
                                selected: imageRow.current
                                title: imageRow.modelData
                                tooltipText: imageRow.fullPath
                                onActivated: root.selectLocalImage(imageRow.modelData)
                            }
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 112
                            visible: root.localImages.length === 0

                            FluentEmptyState {
                                anchors.centerIn: parent
                                width: Math.min(parent.width - 12, 230)
                                iconName: "image"
                                title: root.imageDirectory === ""
                                       ? Language.text("未选择目录")
                                       : Language.text("目录内无图片")
                                description: Language.text("选择包含 PNG / JPG / BMP / TIFF 的目录")
                            }
                        }
                    }

                    FluentDetailSection {
                        title: Language.text("当前图像映射")
                        visible: !root.isMapping
                        contentSpacing: 6

                        Label {
                            Layout.fillWidth: true
                            text: root.hasSourceImage ? root.currentImageName
                                                      : Language.text("未选择图像")
                            color: root.hasSourceImage ? Theme.textSecondary : Theme.textMuted
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                            elide: Text.ElideMiddle

                            ToolTip.visible: currentImageHover.hovered && root.hasSourceImage
                            ToolTip.delay: 450
                            ToolTip.text: root.sourceImagePath
                            HoverHandler { id: currentImageHover }
                        }

                        FluentSwitch {
                            Layout.fillWidth: true
                            text: Language.text("启用映射")
                            checked: {
                                root.mappingRevision
                                return root.imageMappingEnabled
                            }
                            enabled: root.hasSourceImage
                                     && (root.imageMappingAvailable || root.imageMappingEnabled)
                            onToggled: root.setCurrentImageMappingEnabled(checked)
                        }

                        FluentComboBox {
                            Layout.fillWidth: true
                            compact: true
                            enabled: root.hasSourceImage && root.mappingProfiles.length > 0
                            model: root.mappingProfiles
                            currentIndex: {
                                root.mappingRevision
                                return root.imageMappingSource === "profile"
                                        ? root.mappingProfiles.indexOf(root.imageMappingProfileName)
                                        : -1
                            }
                            displayText: {
                                root.mappingRevision
                                if (!root.hasSourceImage)
                                    return Language.text("先选择图像")
                                if (root.imageMappingSource === "file")
                                    return Language.text("使用映射文件")
                                if (root.imageMappingSource === "profile")
                                    return root.imageMappingAvailable
                                           ? root.imageMappingProfileName
                                           : Language.text("映射方案不可用")
                                return root.mappingProfiles.length > 0
                                       ? Language.text("选择已保存映射…")
                                       : Language.text("暂无已保存映射")
                            }
                            onActivated: root.selectMappingProfile(currentText)
                        }

                        FluentButton {
                            Layout.fillWidth: true
                            compact: true
                            iconName: "folder"
                            label: Language.text("选择映射文件…")
                            available: root.hasSourceImage
                            onClicked: root.chooseMappingFile()
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 28
                            visible: root.imageMappingSource === "file"
                                     && root.imageMappingFileName !== ""
                            radius: Theme.controlRadius
                            color: Theme.surface
                            border.width: 1
                            border.color: root.currentMappingError !== ""
                                          ? Theme.danger : Theme.border

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                spacing: 6

                                FluentIcon {
                                    Layout.preferredWidth: 14
                                    Layout.preferredHeight: 14
                                    name: "file"
                                    color: root.currentMappingError !== ""
                                           ? Theme.danger : Theme.textSecondary
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: root.imageMappingFileName
                                    color: Theme.textSecondary
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontMicro
                                    elide: Text.ElideMiddle

                                    ToolTip.visible: mappingFileHover.hovered
                                    ToolTip.delay: 450
                                    ToolTip.text: root.imageMappingFilePath
                                    HoverHandler { id: mappingFileHover }
                                }
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            visible: root.currentMappingError !== ""
                            text: root.currentMappingError
                            color: Theme.danger
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        }

                        Label {
                            Layout.fillWidth: true
                            visible: root.hasSourceImage
                                     && root.imageMappingSource === ""
                                     && root.mappingProfiles.length === 0
                                     && root.currentMappingError === ""
                            text: Language.text("尚无已保存映射标定，可直接选择 JSON 文件")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            wrapMode: Text.WordWrap
                        }
                    }

                    ScrollView {
                        id: leftConfigScroll
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: availableWidth
                        ScrollBar.vertical: FluentScrollBar { }

                        ColumnLayout {
                            width: Math.max(0, leftConfigScroll.availableWidth - 8)
                            spacing: 10

                            FluentDetailSection {
                                title: Language.text("相机")
                                contentSpacing: 6

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    Label {
                                        Layout.preferredWidth: Language.english ? 82 : 54
                                        text: Language.text("源相机")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }
                                    FluentComboBox {
                                        Layout.fillWidth: true
                                        compact: true
                                        model: root.cameraNames
                                        currentIndex: Math.max(0, root.cameraNames.indexOf(root.sourceCamera))
                                        onActivated: root.sourceCamera = currentText
                                    }
                                }
                                FluentButton {
                                    Layout.fillWidth: true
                                    compact: true
                                    iconName: "camera"
                                    label: Language.text("采集源图")
                                    available: !root.busy
                                    onClicked: root.captureImage("source")
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    visible: root.isMapping
                                    spacing: 6
                                    Label {
                                        Layout.preferredWidth: Language.english ? 82 : 54
                                        text: Language.text("目标相机")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }
                                    FluentComboBox {
                                        Layout.fillWidth: true
                                        compact: true
                                        model: root.cameraNames
                                        currentIndex: Math.max(0, root.cameraNames.indexOf(root.targetCamera))
                                        onActivated: root.targetCamera = currentText
                                    }
                                }
                                FluentButton {
                                    Layout.fillWidth: true
                                    visible: root.isMapping
                                    compact: true
                                    iconName: "camera"
                                    label: Language.text("采集目标图")
                                    available: !root.busy
                                    onClicked: root.captureImage("target")
                                }
                            }

                            FluentDetailSection {
                                title: Language.text("轴映射")
                                visible: !root.isMapping
                                contentSpacing: 4
                                Label {
                                    Layout.fillWidth: true
                                    text: Language.text("图像坐标 → 已配置电机轴")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.WordWrap
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 4
                                    Label {
                                        Layout.preferredWidth: 24
                                        text: "X →"
                                        color: Theme.textSecondary
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.DemiBold
                                    }
                                    FluentComboBox {
                                        objectName: "calibrationXAxisCombo"
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 64
                                        Layout.maximumWidth: 220
                                        compact: true
                                        textRole: "label"
                                        accessibleLabel: Language.text("图像 X 对应的电机轴")
                                        enabled: root.axisOptions.length > 1
                                        model: root.axisOptions
                                        currentIndex: root.axisOptionIndex(root.xAxisId)
                                        onActivated: function(index) {
                                            root.xAxisId = String(root.axisOptions[index].id)
                                        }
                                    }
                                    FluentCheckBox {
                                        text: Language.text("取反")
                                        checked: root.invertX
                                        Accessible.name: Language.text("图像 X 轴取反")
                                        ToolTip.visible: hovered
                                        ToolTip.delay: 350
                                        ToolTip.text: Language.text("取反")
                                        onToggled: root.invertX = checked
                                    }
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 4
                                    Label {
                                        Layout.preferredWidth: 24
                                        text: "Y →"
                                        color: Theme.textSecondary
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.DemiBold
                                    }
                                    FluentComboBox {
                                        objectName: "calibrationYAxisCombo"
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 64
                                        Layout.maximumWidth: 220
                                        compact: true
                                        textRole: "label"
                                        accessibleLabel: Language.text("图像 Y 对应的电机轴")
                                        enabled: root.axisOptions.length > 1
                                        model: root.axisOptions
                                        currentIndex: root.axisOptionIndex(root.yAxisId)
                                        onActivated: function(index) {
                                            root.yAxisId = String(root.axisOptions[index].id)
                                        }
                                    }
                                    FluentCheckBox {
                                        text: Language.text("取反")
                                        checked: root.invertY
                                        Accessible.name: Language.text("图像 Y 轴取反")
                                        ToolTip.visible: hovered
                                        ToolTip.delay: 350
                                        ToolTip.text: Language.text("取反")
                                        onToggled: root.invertY = checked
                                    }
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 4
                                    Label {
                                        Layout.preferredWidth: 24
                                        text: "R →"
                                        color: Theme.textSecondary
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.DemiBold
                                    }
                                    FluentComboBox {
                                        objectName: "calibrationRAxisCombo"
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 64
                                        Layout.maximumWidth: 220
                                        compact: true
                                        textRole: "label"
                                        accessibleLabel: Language.text("图像 R 对应的电机轴")
                                        enabled: root.axisOptions.length > 1
                                        model: root.axisOptions
                                        currentIndex: root.axisOptionIndex(root.rAxisId)
                                        onActivated: function(index) {
                                            root.rAxisId = String(root.axisOptions[index].id)
                                        }
                                    }
                                    FluentCheckBox {
                                        text: Language.text("取反")
                                        checked: root.invertR
                                        Accessible.name: Language.text("图像 R 轴取反")
                                        ToolTip.visible: hovered
                                        ToolTip.delay: 350
                                        ToolTip.text: Language.text("取反")
                                        onToggled: root.invertR = checked
                                    }
                                }
                                Label {
                                    Layout.fillWidth: true
                                    visible: root.availableAxisIds.length === 0
                                    text: Language.text("尚无已配置电机轴，请先在运动页添加轴")
                                    color: Theme.warning
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.WordWrap
                                }
                                Label {
                                    Layout.fillWidth: true
                                    visible: root.missingAxisIds.length > 0
                                    text: Language.text("映射轴已不在当前运动配置中：")
                                          + root.missingAxisIds.join("、")
                                    color: Theme.warning
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.WordWrap
                                }
                                Label {
                                    Layout.fillWidth: true
                                    visible: root.calibrationType === "affine9"
                                             && root.rAxisId !== ""
                                    text: Language.text("9 点标定只拟合 X/Y；R 轴仍会保存并可在点表中读取")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.WordWrap
                                }
                            }

                            Label {
                                Layout.fillWidth: true
                                visible: root.isMapping
                                text: Language.text("自动提取或点击添加源点与目标点，至少 4 组对应点")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.WordWrap
                            }
                        }
                    }
                }
            }

            Rectangle {
                objectName: "calibrationImageCard"
                Layout.row: 0
                Layout.column: 1
                Layout.rowSpan: 1
                Layout.columnSpan: 1
                Layout.fillWidth: true
                Layout.fillHeight: !root.isMapping
                Layout.preferredHeight: root.isMapping
                                        ? Math.max(270, Math.round(root.height * 0.47))
                                        : -1
                Layout.minimumHeight: root.isMapping ? 250 : 0
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    FluentPanelHeader {
                        title: Language.text("图像")
                        meta: root.imageSummary
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 8

                        Rectangle {
                            id: sourcePane
                            objectName: "calibrationSourcePane"
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: Theme.radiusLarge
                            color: Theme.imageCanvas
                            border.width: 1
                            border.color: Theme.border
                            clip: true
                            onWidthChanged: root.reclampPaneView("source", sourcePane,
                                                                 root.sourceImageWidth,
                                                                 root.sourceImageHeight)
                            onHeightChanged: root.reclampPaneView("source", sourcePane,
                                                                  root.sourceImageWidth,
                                                                  root.sourceImageHeight)

                            Item {
                                id: sourceLayer
                                x: root.sourcePanX
                                y: root.sourcePanY
                                width: sourcePane.width
                                height: sourcePane.height
                                transform: Scale {
                                    origin.x: 0
                                    origin.y: 0
                                    xScale: root.sourceZoom
                                    yScale: root.sourceZoom
                                }

                                Image {
                                    id: sourceImage
                                    anchors.fill: parent
                                    fillMode: Image.PreserveAspectFit
                                    source: root.imageSource(root.sourceImagePath)
                                    cache: false
                                    onStatusChanged: {
                                        if (status === Image.Ready) {
                                            root.sourceImageWidth = sourceImage.implicitWidth
                                            root.sourceImageHeight = sourceImage.implicitHeight
                                            root.sourceImageLoadError = ""
                                        } else if (status === Image.Error) {
                                            root.sourceImageWidth = 0
                                            root.sourceImageHeight = 0
                                            root.sourceImageLoadError = Language.text("图像加载失败")
                                        } else if (status === Image.Loading) {
                                            root.sourceImageLoadError = ""
                                        }
                                    }
                                }
                            }
                            Repeater {
                                model: pointModel
                                delegate: Item {
                                    id: sourceMarker
                                    required property int index
                                    required property real px
                                    required property real py
                                    required property real rawPx
                                    required property real rawPy
                                    required property string imagePath
                                    visible: sourceMarker.imagePath === ""
                                             || sourceMarker.imagePath === root.sourceImagePath
                                    x: root.pointScreenX(sourcePane, root.sourceImageWidth,
                                                         root.sourceImageHeight, rawPx,
                                                         root.sourceZoom, root.sourcePanX) - 9
                                    y: root.pointScreenY(sourcePane, root.sourceImageWidth,
                                                         root.sourceImageHeight, rawPy,
                                                         root.sourceZoom, root.sourcePanY) - 9
                                    width: 18; height: 18
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 14; height: 14; radius: 7
                                        color: Theme.accent
                                        border.width: 2; border.color: Theme.textOnAccent
                                    }
                                    Label {
                                        anchors.centerIn: parent
                                        text: sourceMarker.index + 1
                                        color: Theme.textOnAccent
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMicro
                                    }
                                }
                            }
                            Rectangle {
                                visible: root.isMapping && root.pendingSourceX >= 0
                                x: root.pointScreenX(sourcePane, root.sourceImageWidth,
                                                     root.sourceImageHeight, root.pendingSourceX,
                                                     root.sourceZoom, root.sourcePanX) - 8
                                y: root.pointScreenY(sourcePane, root.sourceImageWidth,
                                                     root.sourceImageHeight, root.pendingSourceY,
                                                     root.sourceZoom, root.sourcePanY) - 8
                                width: 16; height: 16; radius: 8
                                color: "transparent"
                                border.width: 2
                                border.color: Theme.accent
                            }
                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton
                                property real pressX: 0
                                property real pressY: 0
                                property real lastX: 0
                                property real lastY: 0
                                property bool dragged: false
                                cursorShape: root.sourceZoom > 1.001
                                             ? (pressed && dragged ? Qt.ClosedHandCursor
                                                                   : Qt.OpenHandCursor)
                                             : Qt.CrossCursor
                                onPressed: function(mouse) {
                                    dragged = false
                                    pressX = mouse.x
                                    pressY = mouse.y
                                    lastX = mouse.x
                                    lastY = mouse.y
                                }
                                onPositionChanged: function(mouse) {
                                    if (!pressed || root.sourceZoom <= 1.001)
                                        return
                                    if (!dragged) {
                                        if (Math.abs(mouse.x - pressX) + Math.abs(mouse.y - pressY) <= 4)
                                            return
                                        dragged = true
                                        lastX = pressX
                                        lastY = pressY
                                    }
                                    root.panPaneBy("source", sourcePane, root.sourceImageWidth,
                                                   root.sourceImageHeight,
                                                   mouse.x - lastX, mouse.y - lastY)
                                    lastX = mouse.x
                                    lastY = mouse.y
                                }
                                onCanceled: dragged = false
                                onWheel: function(wheel) {
                                    wheel.accepted = true
                                    if (root.sourceImageWidth <= 0 || root.sourceImageHeight <= 0)
                                        return
                                    var factor = wheel.angleDelta.y > 0 ? 1.15 : 0.87
                                    root.zoomPaneBy("source", sourcePane, root.sourceImageWidth,
                                                    root.sourceImageHeight, factor,
                                                    wheel.x, wheel.y)
                                }
                                onClicked: function(mouse) {
                                    if (dragged)
                                        return
                                    if (root.sourceImageWidth <= 0 || root.sourceImageHeight <= 0)
                                        return
                                    var px = root.pixelFromScreenX(sourcePane, root.sourceImageWidth,
                                                                   root.sourceImageHeight, mouse.x,
                                                                   root.sourceZoom, root.sourcePanX)
                                    var py = root.pixelFromScreenY(sourcePane, root.sourceImageWidth,
                                                                   root.sourceImageHeight, mouse.y,
                                                                   root.sourceZoom, root.sourcePanY)
                                    if (px >= 0 && py >= 0 && px <= root.sourceImageWidth
                                            && py <= root.sourceImageHeight)
                                        root.addSourcePoint(px, py)
                                }
                            }
                            FluentEmptyState {
                                anchors.centerIn: parent
                                width: Math.min(parent.width - 32, 300)
                                visible: root.sourceImagePath === ""
                                         || root.sourceImageLoadError !== ""
                                iconName: root.sourceImageLoadError !== "" ? "warning" : "camera"
                                title: root.sourceImageLoadError !== ""
                                       ? root.sourceImageLoadError
                                       : Language.text("未采集源图")
                                description: root.sourceImageLoadError !== ""
                                             ? Language.text("请重新采集或选择有效的图片文件")
                                             : Language.text("采集源图后，在图上点选或运行特征脚本")
                            }
                            Rectangle {
                                anchors.left: parent.left
                                anchors.top: parent.top
                                anchors.margins: 8
                                width: Math.min(sourceHud.implicitWidth + 20, sourcePane.width - 16)
                                height: 24
                                radius: 12
                                color: Theme.surfaceRaised
                                border.width: 1
                                border.color: Theme.border
                                ToolTip.visible: sourceHudHover.hovered && root.hasSourceImage
                                ToolTip.delay: 450
                                ToolTip.text: root.sourceImagePath
                                HoverHandler { id: sourceHudHover }

                                Label {
                                    id: sourceHud
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: root.hasSourceImage
                                          ? (root.isMapping ? Language.text("源图") + " · " : "")
                                            + root.currentImageName
                                          : Language.text("源图")
                                    color: Theme.textSecondary
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontMicro
                                    elide: Text.ElideMiddle
                                }
                            }

                            Rectangle {
                                objectName: "calibrationSourceZoomBar"
                                visible: root.hasSourceImage && root.sourceImageWidth > 0
                                         && root.sourceImageLoadError === ""
                                z: 4
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.margins: 8
                                width: sourceZoomRow.implicitWidth + 8
                                height: 34
                                radius: Theme.radiusXLarge
                                color: Theme.surfaceRaised
                                border.width: 1
                                border.color: Theme.borderStrong

                                RowLayout {
                                    id: sourceZoomRow
                                    anchors.centerIn: parent
                                    spacing: 2

                                    FluentButton {
                                        objectName: "calibrationSourceZoomOutButton"
                                        compact: true
                                        kind: "subtle"
                                        iconName: "minus"
                                        label: ""
                                        available: root.sourceZoom > root.imageMinZoom + 0.001
                                        onClicked: root.zoomPaneBy("source", sourcePane,
                                                                   root.sourceImageWidth,
                                                                   root.sourceImageHeight, 0.8)
                                        ToolTip.visible: hovered
                                        ToolTip.delay: 450
                                        ToolTip.text: Language.text("缩小")
                                    }
                                    FluentButton {
                                        objectName: "calibrationSourceZoomResetButton"
                                        compact: true
                                        kind: "subtle"
                                        label: Math.round(root.sourceZoom * 100) + "%"
                                        Accessible.name: Language.text("恢复视图到 100%")
                                        onClicked: root.resetPaneZoom("source")
                                        ToolTip.visible: hovered
                                        ToolTip.delay: 450
                                        ToolTip.text: Language.text("恢复到 100%")
                                    }
                                    FluentButton {
                                        objectName: "calibrationSourceZoomInButton"
                                        compact: true
                                        kind: "subtle"
                                        iconName: "plus"
                                        label: ""
                                        available: root.sourceZoom < root.imageMaxZoom - 0.001
                                        onClicked: root.zoomPaneBy("source", sourcePane,
                                                                   root.sourceImageWidth,
                                                                   root.sourceImageHeight, 1.25)
                                        ToolTip.visible: hovered
                                        ToolTip.delay: 450
                                        ToolTip.text: Language.text("放大")
                                    }
                                }
                            }
                        }

                        Rectangle {
                            id: targetPane
                            objectName: "calibrationTargetPane"
                            visible: root.isMapping
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: Theme.radiusLarge
                            color: Theme.imageCanvas
                            border.width: 1
                            border.color: Theme.border
                            clip: true
                            onWidthChanged: root.reclampPaneView("target", targetPane,
                                                                 root.targetImageWidth,
                                                                 root.targetImageHeight)
                            onHeightChanged: root.reclampPaneView("target", targetPane,
                                                                  root.targetImageWidth,
                                                                  root.targetImageHeight)

                            Item {
                                id: targetLayer
                                x: root.targetPanX
                                y: root.targetPanY
                                width: targetPane.width
                                height: targetPane.height
                                transform: Scale {
                                    origin.x: 0
                                    origin.y: 0
                                    xScale: root.targetZoom
                                    yScale: root.targetZoom
                                }

                                Image {
                                    id: targetImage
                                    anchors.fill: parent
                                    fillMode: Image.PreserveAspectFit
                                    source: root.imageSource(root.targetImagePath)
                                    cache: false
                                    onStatusChanged: {
                                        if (status === Image.Ready) {
                                            root.targetImageWidth = targetImage.implicitWidth
                                            root.targetImageHeight = targetImage.implicitHeight
                                            root.targetImageLoadError = ""
                                        } else if (status === Image.Error) {
                                            root.targetImageWidth = 0
                                            root.targetImageHeight = 0
                                            root.targetImageLoadError = Language.text("图像加载失败")
                                        } else if (status === Image.Loading) {
                                            root.targetImageLoadError = ""
                                        }
                                    }
                                }
                            }
                            Repeater {
                                model: pointModel
                                delegate: Item {
                                    id: targetMarker
                                    required property int index
                                    required property real mx
                                    required property real my
                                    x: root.pointScreenX(targetPane, root.targetImageWidth,
                                                         root.targetImageHeight, mx,
                                                         root.targetZoom, root.targetPanX) - 9
                                    y: root.pointScreenY(targetPane, root.targetImageWidth,
                                                         root.targetImageHeight, my,
                                                         root.targetZoom, root.targetPanY) - 9
                                    width: 18; height: 18
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 14; height: 14; radius: 7
                                        color: Theme.warning
                                        border.width: 2; border.color: Theme.textOnAccent
                                    }
                                    Label {
                                        anchors.centerIn: parent
                                        text: targetMarker.index + 1
                                        color: Theme.textOnAccent
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMicro
                                    }
                                }
                            }
                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton
                                property real pressX: 0
                                property real pressY: 0
                                property real lastX: 0
                                property real lastY: 0
                                property bool dragged: false
                                cursorShape: root.targetZoom > 1.001
                                             ? (pressed && dragged ? Qt.ClosedHandCursor
                                                                   : Qt.OpenHandCursor)
                                             : Qt.CrossCursor
                                onPressed: function(mouse) {
                                    dragged = false
                                    pressX = mouse.x
                                    pressY = mouse.y
                                    lastX = mouse.x
                                    lastY = mouse.y
                                }
                                onPositionChanged: function(mouse) {
                                    if (!pressed || root.targetZoom <= 1.001)
                                        return
                                    if (!dragged) {
                                        if (Math.abs(mouse.x - pressX) + Math.abs(mouse.y - pressY) <= 4)
                                            return
                                        dragged = true
                                        lastX = pressX
                                        lastY = pressY
                                    }
                                    root.panPaneBy("target", targetPane, root.targetImageWidth,
                                                   root.targetImageHeight,
                                                   mouse.x - lastX, mouse.y - lastY)
                                    lastX = mouse.x
                                    lastY = mouse.y
                                }
                                onCanceled: dragged = false
                                onWheel: function(wheel) {
                                    wheel.accepted = true
                                    if (root.targetImageWidth <= 0 || root.targetImageHeight <= 0)
                                        return
                                    var factor = wheel.angleDelta.y > 0 ? 1.15 : 0.87
                                    root.zoomPaneBy("target", targetPane, root.targetImageWidth,
                                                    root.targetImageHeight, factor,
                                                    wheel.x, wheel.y)
                                }
                                onClicked: function(mouse) {
                                    if (dragged)
                                        return
                                    if (root.targetImageWidth <= 0 || root.targetImageHeight <= 0)
                                        return
                                    var tx = root.pixelFromScreenX(targetPane, root.targetImageWidth,
                                                                   root.targetImageHeight, mouse.x,
                                                                   root.targetZoom, root.targetPanX)
                                    var ty = root.pixelFromScreenY(targetPane, root.targetImageWidth,
                                                                   root.targetImageHeight, mouse.y,
                                                                   root.targetZoom, root.targetPanY)
                                    if (tx >= 0 && ty >= 0 && tx <= root.targetImageWidth
                                            && ty <= root.targetImageHeight)
                                        root.addTargetPoint(tx, ty)
                                }
                            }
                            FluentEmptyState {
                                anchors.centerIn: parent
                                width: Math.min(parent.width - 32, 300)
                                visible: root.targetImagePath === ""
                                         || root.targetImageLoadError !== ""
                                iconName: root.targetImageLoadError !== "" ? "warning" : "camera"
                                title: root.targetImageLoadError !== ""
                                       ? root.targetImageLoadError
                                       : Language.text("未采集目标图")
                                description: root.targetImageLoadError !== ""
                                             ? Language.text("请重新采集或选择有效的图片文件")
                                             : Language.text("采集目标图后，点选与源点对应的目标点")
                            }
                            Rectangle {
                                anchors.left: parent.left
                                anchors.top: parent.top
                                anchors.margins: 8
                                width: Math.min(targetHud.implicitWidth + 20, targetPane.width - 16)
                                height: 24
                                radius: 12
                                color: Theme.surfaceRaised
                                border.width: 1
                                border.color: Theme.border
                                ToolTip.visible: targetHudHover.hovered && root.hasTargetImage
                                ToolTip.delay: 450
                                ToolTip.text: root.targetImagePath
                                HoverHandler { id: targetHudHover }

                                Label {
                                    id: targetHud
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: root.hasTargetImage
                                          ? Language.text("目标图") + " · " + root.targetImageName
                                          : Language.text("目标图")
                                    color: Theme.textSecondary
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontMicro
                                    elide: Text.ElideMiddle
                                }
                            }

                            Rectangle {
                                objectName: "calibrationTargetZoomBar"
                                visible: root.hasTargetImage && root.targetImageWidth > 0
                                         && root.targetImageLoadError === ""
                                z: 4
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.margins: 8
                                width: targetZoomRow.implicitWidth + 8
                                height: 34
                                radius: Theme.radiusXLarge
                                color: Theme.surfaceRaised
                                border.width: 1
                                border.color: Theme.borderStrong

                                RowLayout {
                                    id: targetZoomRow
                                    anchors.centerIn: parent
                                    spacing: 2

                                    FluentButton {
                                        objectName: "calibrationTargetZoomOutButton"
                                        compact: true
                                        kind: "subtle"
                                        iconName: "minus"
                                        label: ""
                                        available: root.targetZoom > root.imageMinZoom + 0.001
                                        onClicked: root.zoomPaneBy("target", targetPane,
                                                                   root.targetImageWidth,
                                                                   root.targetImageHeight, 0.8)
                                        ToolTip.visible: hovered
                                        ToolTip.delay: 450
                                        ToolTip.text: Language.text("缩小")
                                    }
                                    FluentButton {
                                        objectName: "calibrationTargetZoomResetButton"
                                        compact: true
                                        kind: "subtle"
                                        label: Math.round(root.targetZoom * 100) + "%"
                                        Accessible.name: Language.text("恢复视图到 100%")
                                        onClicked: root.resetPaneZoom("target")
                                        ToolTip.visible: hovered
                                        ToolTip.delay: 450
                                        ToolTip.text: Language.text("恢复到 100%")
                                    }
                                    FluentButton {
                                        objectName: "calibrationTargetZoomInButton"
                                        compact: true
                                        kind: "subtle"
                                        iconName: "plus"
                                        label: ""
                                        available: root.targetZoom < root.imageMaxZoom - 0.001
                                        onClicked: root.zoomPaneBy("target", targetPane,
                                                                   root.targetImageWidth,
                                                                   root.targetImageHeight, 1.25)
                                        ToolTip.visible: hovered
                                        ToolTip.delay: 450
                                        ToolTip.text: Language.text("放大")
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: stepFlow.implicitHeight + 24
                        radius: Theme.controlRadius
                        color: Theme.surface
                        border.width: 1
                        border.color: Theme.border

                        Flow {
                            id: stepFlow
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            anchors.topMargin: 12
                            spacing: 14

                            Repeater {
                                model: root.stepModel
                                delegate: RowLayout {
                                    id: stepItem
                                    required property var modelData
                                    required property int index

                                    spacing: 6
                                    Rectangle {
                                        Layout.preferredWidth: 18
                                        Layout.preferredHeight: 18
                                        radius: 9
                                        color: stepItem.modelData.state === "done"
                                               ? Theme.successSoft : "transparent"
                                        border.width: 1
                                        border.color: stepItem.modelData.state === "done" ? Theme.success
                                                    : stepItem.modelData.state === "now" ? Theme.accent
                                                    : Theme.borderStrong
                                        Label {
                                            anchors.centerIn: parent
                                            text: stepItem.index + 1
                                            color: stepItem.modelData.state === "done" ? Theme.success
                                                 : stepItem.modelData.state === "now" ? Theme.accent
                                                 : Theme.textMuted
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontMicro
                                            font.weight: Font.DemiBold
                                        }
                                    }
                                    Label {
                                        text: stepItem.modelData.label
                                        color: stepItem.modelData.state === "now" ? Theme.textPrimary
                                             : stepItem.modelData.state === "done" ? Theme.textSecondary
                                             : Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: stepItem.modelData.state === "now" ? Font.DemiBold : Font.Medium
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                objectName: "calibrationResultCard"
                Layout.row: root.isMapping ? 1 : 0
                Layout.column: root.isMapping ? 1 : 2
                Layout.rowSpan: 1
                Layout.columnSpan: 1
                Layout.fillWidth: root.isMapping
                Layout.preferredWidth: root.isMapping
                                       ? -1
                                       : Math.max(360, Math.min(430, root.width * 0.35))
                Layout.minimumWidth: root.isMapping ? 0 : 356
                Layout.maximumWidth: root.isMapping ? Number.POSITIVE_INFINITY : 440
                Layout.minimumHeight: root.isMapping ? 190 : 0
                Layout.fillHeight: true
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    FluentPanelHeader {
                        title: Language.text("标定结果")
                    }

                    ScrollView {
                        id: pointPanelScroll
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: availableWidth
                        ScrollBar.vertical: FluentScrollBar { }

                        ColumnLayout {
                            width: Math.max(0, pointPanelScroll.availableWidth - 8)
                            spacing: 8

                            FluentDetailSection {
                                objectName: "calibrationStationProductionReadiness"
                                title: Language.text("整站生产就绪")
                                tagText: root.stationProductionReadinessLabel
                                tagTone: root.stationProductionReadinessTone
                                contentSpacing: 5

                                Label {
                                    objectName: "calibrationStationProductionSummary"
                                    Layout.fillWidth: true
                                    text: root.stationProductionReadinessSummary
                                    color: Theme.textSecondary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.WordWrap
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2
                                    visible: root.stationProductionBlockers.length > 0

                                    Repeater {
                                        model: root.stationProductionBlockers
                                        delegate: Label {
                                            required property var modelData
                                            Layout.fillWidth: true
                                            text: "• " + String(modelData.message || "")
                                            color: Theme.danger
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            wrapMode: Text.Wrap
                                        }
                                    }
                                }
                            }

                            FluentDetailSection {
                                title: Language.text("拟合结果")
                                tagText: root.fitValid ? root.fittedModelText : ""
                                tagTone: root.fitValid
                                         ? (root.fitWithinTolerance ? "success" : "warning")
                                         : "neutral"
                                contentSpacing: 6

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Label {
                                        Layout.preferredWidth: 92
                                        text: Language.text("RMS 误差")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        horizontalAlignment: Text.AlignRight
                                        text: root.fitValid
                                              ? root.residualRms.toFixed(3) + " px" : "—"
                                        color: root.fitValid
                                               ? (root.fitWithinTolerance ? Theme.success : Theme.warning)
                                               : Theme.textMuted
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontBody
                                        font.weight: Font.DemiBold
                                    }
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Label {
                                        Layout.preferredWidth: 92
                                        text: Language.text("最大残差")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        horizontalAlignment: Text.AlignRight
                                        text: root.fitValid
                                              ? root.maximumResidual.toFixed(3) + " px" : "—"
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontBody
                                    }
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    visible: root.fitHintVisible
                                    Layout.preferredHeight: fitHintLabel.implicitHeight + 14
                                    radius: Theme.controlRadius
                                    color: Theme.surface
                                    border.width: 1
                                    border.color: Theme.border

                                    Label {
                                        id: fitHintLabel
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.margins: 7
                                        text: root.fitHintText
                                        color: root.fitValid && !root.fitWithinTolerance
                                               ? Theme.warning : Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                    }
                                }
                            }

                            FluentDetailSection {
                                title: Language.text("标定点")
                                tagText: pointModel.count + " / " + root.requiredPoints
                                tagTone: root.pointsReady ? "success" : "neutral"
                                contentSpacing: 6

                                Label {
                                    Layout.fillWidth: true
                                    text: root.isMapping
                                          ? Language.text("先点源图，再点目标图；也可对两张图分别运行脚本")
                                          : Language.text("运行脚本自动找特征点（换图后再次提取会追加新点），再填写机械坐标")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.WordWrap
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 28
                                    visible: pointModel.count > 0
                                    radius: Theme.controlRadius
                                    color: Theme.tableHeader

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 4
                                        anchors.rightMargin: 8
                                        spacing: 3

                                        Label {
                                            Layout.preferredWidth: 16
                                            text: "#"
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            font.weight: Font.DemiBold
                                        }
                                        Label {
                                            Layout.preferredWidth: root.pointColumnWidth
                                            Layout.minimumWidth: root.pointColumnWidth
                                            Layout.maximumWidth: root.pointColumnWidth
                                            horizontalAlignment: Text.AlignRight
                                            text: root.isMapping ? Language.text("源 px") : "px X"
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            font.weight: Font.DemiBold
                                        }
                                        Label {
                                            Layout.preferredWidth: root.pointColumnWidth
                                            Layout.minimumWidth: root.pointColumnWidth
                                            Layout.maximumWidth: root.pointColumnWidth
                                            horizontalAlignment: Text.AlignRight
                                            text: root.isMapping ? Language.text("源 py") : "px Y"
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            font.weight: Font.DemiBold
                                        }
                                        Label {
                                            Layout.preferredWidth: root.pointColumnWidth
                                            Layout.minimumWidth: root.pointColumnWidth
                                            Layout.maximumWidth: root.pointColumnWidth
                                            horizontalAlignment: Text.AlignRight
                                            text: root.isMapping ? Language.text("目标 px") : "mm X"
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            font.weight: Font.DemiBold
                                        }
                                        Label {
                                            Layout.preferredWidth: root.pointColumnWidth
                                            Layout.minimumWidth: root.pointColumnWidth
                                            Layout.maximumWidth: root.pointColumnWidth
                                            horizontalAlignment: Text.AlignRight
                                            text: root.isMapping ? Language.text("目标 py") : "mm Y"
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            font.weight: Font.DemiBold
                                        }
                                        Label {
                                            visible: root.showRAxisColumn
                                            Layout.preferredWidth: 42
                                            horizontalAlignment: Text.AlignRight
                                            text: "R°"
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fontMicro
                                            font.weight: Font.DemiBold
                                        }
                                        Item {
                                            visible: !root.isMapping
                                            Layout.preferredWidth: 26
                                        }
                                        Item {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 24
                                            Layout.preferredWidth: 24
                                        }
                                    }
                                }

                                ListView {
                                    id: pointList
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: Math.max(72, Math.min(340, pointModel.count * 34 + 4))
                                    visible: pointModel.count > 0
                                    model: pointModel
                                    spacing: 3
                                    clip: true
                                    ScrollBar.vertical: FluentScrollBar { }

                                    delegate: RowLayout {
                                        id: pointRow
                                        objectName: "calibrationPointRow"
                                        required property int index
                                        required property real px
                                        required property real py
                                        required property real mx
                                        required property real my
                                        required property real mr
                                        required property string mappingError
                                        readonly property string mappingIssue: String(mappingError || "")
                                        readonly property string pixelFieldHint: mappingIssue !== ""
                                                ? mappingIssue
                                                : (!root.isMapping && root.imageMappingEnabled
                                                   ? Language.text("由原始像素映射得到") : "")
                                        x: 4
                                        width: Math.max(0, ListView.view.width - 12)
                                        spacing: 3

                                        Label {
                                            Layout.preferredWidth: 16
                                            text: pointRow.index + 1
                                            color: Theme.textMuted
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontCaption
                                        }
                                        PointNumberField {
                                            id: pxField
                                            objectName: "calibrationPointPxField"
                                            coordinateText: Number(pointRow.px).toFixed(1)
                                            readOnly: !root.isMapping && root.imageMappingEnabled
                                            invalid: pointRow.mappingIssue !== ""
                                            color: readOnly ? Theme.textMuted : Theme.textPrimary
                                            ToolTip.visible: pxField.hovered && pointRow.pixelFieldHint !== ""
                                            ToolTip.delay: 300
                                            ToolTip.text: pointRow.pixelFieldHint
                                            onValueCommitted: value => root.updatePoint(pointRow.index, "px", value)
                                        }
                                        PointNumberField {
                                            id: pyField
                                            objectName: "calibrationPointPyField"
                                            coordinateText: Number(pointRow.py).toFixed(1)
                                            readOnly: !root.isMapping && root.imageMappingEnabled
                                            invalid: pointRow.mappingIssue !== ""
                                            color: readOnly ? Theme.textMuted : Theme.textPrimary
                                            ToolTip.visible: pyField.hovered && pointRow.pixelFieldHint !== ""
                                            ToolTip.delay: 300
                                            ToolTip.text: pointRow.pixelFieldHint
                                            onValueCommitted: value => root.updatePoint(pointRow.index, "py", value)
                                        }
                                        PointNumberField {
                                            objectName: "calibrationPointMxField"
                                            coordinateText: Number(pointRow.mx).toFixed(root.isMapping ? 1 : 3)
                                            onValueCommitted: value => root.updatePoint(pointRow.index, "mx", value)
                                        }
                                        PointNumberField {
                                            objectName: "calibrationPointMyField"
                                            coordinateText: Number(pointRow.my).toFixed(root.isMapping ? 1 : 3)
                                            onValueCommitted: value => root.updatePoint(pointRow.index, "my", value)
                                        }
                                        PointNumberField {
                                            objectName: "calibrationPointMrField"
                                            coordinateText: Number(pointRow.mr).toFixed(1)
                                            visible: root.showRAxisColumn
                                            columnWidth: 42
                                            onValueCommitted: value => root.updatePoint(pointRow.index, "mr", value)
                                        }
                                        FluentButton {
                                            visible: !root.isMapping
                                            Layout.preferredWidth: 26
                                            Layout.preferredHeight: 28
                                            compact: true
                                            kind: "subtle"
                                            iconName: "motion"
                                            label: ""
                                            Accessible.name: Language.text("读取轴坐标")
                                            ToolTip.visible: hovered
                                            ToolTip.delay: 450
                                            ToolTip.text: Language.text("读取轴坐标")
                                            onClicked: root.readAxisToPoint(pointRow.index)
                                        }
                                        Item {
                                            visible: root.isMapping
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 1
                                        }
                                        FluentButton {
                                            Layout.preferredWidth: 24
                                            Layout.preferredHeight: 28
                                            compact: true
                                            kind: "subtle"
                                            iconName: "close"
                                            label: ""
                                            Accessible.name: Language.text("删除标定点")
                                            ToolTip.visible: hovered
                                            ToolTip.delay: 450
                                            ToolTip.text: Language.text("删除标定点")
                                            onClicked: root.removePoint(pointRow.index)
                                        }
                                    }
                                }

                                Item {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 96
                                    visible: pointModel.count === 0

                                    FluentEmptyState {
                                        anchors.centerIn: parent
                                        width: Math.min(parent.width - 12, 280)
                                        iconName: "calibration"
                                        title: Language.text("还没有标定点")
                                        description: root.isMapping
                                                     ? Language.text("在源图和目标图上依次点选对应点")
                                                     : Language.text("在图像上点选，或运行特征脚本自动提取")
                                    }
                                }
                            }

                            FluentDetailSection {
                                title: Language.text("特征脚本")
                                contentSpacing: 8

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("自动提取特征点，返回 {x, y} 数组")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        elide: Text.ElideRight
                                    }
                                    FluentButton {
                                        compact: true
                                        kind: "subtle"
                                        iconName: "expand"
                                        label: Language.text("编辑")
                                        onClicked: {
                                            featureScriptDialog.helperText = Language.text(
                                                        "放大编辑特征脚本 · Esc 取消 · Ctrl/Cmd + Enter 保存")
                                            featureScriptDialog.openFor(Language.text("编辑特征脚本"),
                                                                        root.featureScript)
                                        }
                                    }
                                }
                                FluentTextArea {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 80
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontMicro
                                    text: root.featureScript
                                    wrapMode: TextEdit.Wrap
                                    onTextChanged: root.featureScript = text
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 4
                                    FluentButton {
                                        Layout.fillWidth: true
                                        compact: true
                                        label: Language.text("脚本提取源图")
                                        available: !root.busy
                                        onClicked: root.runFeatureScript("source")
                                    }
                                    FluentButton {
                                        visible: root.isMapping
                                        Layout.fillWidth: true
                                        compact: true
                                        label: Language.text("脚本提取目标图")
                                        available: !root.busy
                                        onClicked: root.runFeatureScript("target")
                                    }
                                }
                            }

                            FluentDetailSection {
                                title: Language.text("标定方案")
                                contentSpacing: 6

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    FluentComboBox {
                                        id: profileSelector
                                        objectName: "calibrationProfileSelector"
                                        Layout.fillWidth: true
                                        Layout.preferredWidth: Theme.fieldMediumWidth
                                        Layout.minimumWidth: 132
                                        Layout.maximumWidth: Theme.fieldMediumWidth
                                        Layout.preferredHeight: 30
                                        compact: true
                                        editable: true
                                        model: root.profileNames
                                        accessibleLabel: Language.text("标定方案")
                                        onTextEdited: function(text) {
                                            root.handleProfileEdit(text)
                                        }
                                        onActivated: function(index) {
                                            root.selectProfile(profileSelector.textAt(index))
                                        }
                                        onModelChanged: Qt.callLater(function() {
                                            if (profileSelector)
                                                profileSelector.syncFromProfileName()
                                        })
                                        Component.onCompleted: syncFromProfileName()
                                        function syncFromProfileName() {
                                            var next = String(root.profileName || "")
                                            if (editText !== next)
                                                editText = next
                                        }
                                    }
                                    FluentButton {
                                        objectName: "calibrationLoadProfileButton"
                                        compact: true
                                        label: Language.text("载入方案")
                                        available: root.profileExists
                                        onClicked: root.loadProfileByName()
                                    }
                                    FluentButton {
                                        objectName: "calibrationDeleteProfileButton"
                                        compact: true
                                        kind: "danger"
                                        label: Language.text("删除标定")
                                        available: root.profileExists
                                        onClicked: root.requestDeleteCalibration()
                                    }
                                    Item { Layout.fillWidth: true }
                                }

                                Label {
                                    objectName: "calibrationProfileMeta"
                                    Layout.fillWidth: true
                                    visible: text !== ""
                                    text: root.profileMeta(root.profileName)
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    elide: Text.ElideRight
                                }
                            }

                            FluentDetailSection {
                                title: Language.text("设备绑定")
                                tagText: root.profileExists && root.selectedProfileVersion > 0
                                         ? "v" + root.selectedProfileVersion : ""
                                tagTone: "neutral"
                                contentSpacing: 7

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    FluentTag {
                                        objectName: "calibrationDeviceStatusTag"
                                        text: root.deviceValidationLabel
                                        tone: root.deviceValidationTone
                                    }
                                    FluentTag {
                                        objectName: "calibrationProductionStatusTag"
                                        text: root.productionAccessLabel
                                        tone: root.productionAccessTone
                                    }
                                    Item { Layout.fillWidth: true }
                                }

                                Label {
                                    Layout.fillWidth: true
                                    text: root.profileExists
                                          ? Language.text("设备指纹") + " "
                                            + root.deviceFingerprintShort
                                            + " · " + Language.text("标定标识") + " "
                                            + root.calibrationVersionShort
                                          : Language.text("保存或载入方案后生成设备指纹与版本标识")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamilyMono
                                    font.pixelSize: Theme.fontMicro
                                    elide: Text.ElideMiddle

                                    ToolTip.visible: fingerprintHover.hovered
                                    ToolTip.delay: 450
                                    ToolTip.text: root.deviceValidationFingerprint
                                    HoverHandler { id: fingerprintHover }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: blockerColumn.implicitHeight + 14
                                    visible: root.deviceValidationBlockers.length > 0
                                    radius: Theme.controlRadius
                                    color: Theme.dangerSoft
                                    border.width: 1
                                    border.color: Theme.danger

                                    ColumnLayout {
                                        id: blockerColumn
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        anchors.topMargin: 6
                                        spacing: 2

                                        Repeater {
                                            model: root.deviceValidationBlockers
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
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Label {
                                        Layout.preferredWidth: 68
                                        text: Language.text("设备标识")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }
                                    FluentTextField {
                                        objectName: "calibrationDeviceIdField"
                                        Layout.preferredWidth: 200
                                        Layout.maximumWidth: 200
                                        Layout.preferredHeight: 30
                                        compact: true
                                        text: root.deviceIdText
                                        placeholderText: Language.text("相机或设备唯一标识")
                                        accessibleLabel: Language.text("设备标识")
                                        onTextEdited: {
                                            root.deviceIdText = text
                                            root.deviceBindingDirty = true
                                        }
                                    }
                                    Item { Layout.fillWidth: true }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Label {
                                        Layout.preferredWidth: 68
                                        text: Language.text("设备序列号")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }
                                    FluentTextField {
                                        objectName: "calibrationDeviceSerialField"
                                        Layout.preferredWidth: 200
                                        Layout.maximumWidth: 200
                                        Layout.preferredHeight: 30
                                        compact: true
                                        text: root.deviceSerialText
                                        placeholderText: Language.text("出厂序列号")
                                        accessibleLabel: Language.text("设备序列号")
                                        onTextEdited: {
                                            root.deviceSerialText = text
                                            root.deviceBindingDirty = true
                                        }
                                    }
                                    Item { Layout.fillWidth: true }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Label {
                                        Layout.preferredWidth: 68
                                        text: Language.text("当前分辨率")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }
                                    FluentTextField {
                                        objectName: "calibrationDeviceWidthField"
                                        Layout.preferredWidth: 74
                                        Layout.maximumWidth: 74
                                        Layout.preferredHeight: 30
                                        compact: true
                                        text: root.deviceImageWidthText
                                        placeholderText: "W"
                                        horizontalAlignment: TextInput.AlignRight
                                        font.family: Theme.fontFamilyMono
                                        accessibleLabel: Language.text("当前图像宽度")
                                        onTextEdited: {
                                            root.deviceImageWidthText = text
                                            root.deviceBindingDirty = true
                                        }
                                    }
                                    Label {
                                        text: "×"
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontCaption
                                    }
                                    FluentTextField {
                                        objectName: "calibrationDeviceHeightField"
                                        Layout.preferredWidth: 74
                                        Layout.maximumWidth: 74
                                        Layout.preferredHeight: 30
                                        compact: true
                                        text: root.deviceImageHeightText
                                        placeholderText: "H"
                                        horizontalAlignment: TextInput.AlignRight
                                        font.family: Theme.fontFamilyMono
                                        accessibleLabel: Language.text("当前图像高度")
                                        onTextEdited: {
                                            root.deviceImageHeightText = text
                                            root.deviceBindingDirty = true
                                        }
                                    }
                                    Item { Layout.fillWidth: true }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 5

                                    Label {
                                        Layout.preferredWidth: 68
                                        text: Language.text("像素 ROI")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }
                                    FluentTextField {
                                        objectName: "calibrationDeviceRoiXField"
                                        Layout.preferredWidth: 52
                                        Layout.maximumWidth: 52
                                        Layout.preferredHeight: 30
                                        compact: true
                                        text: root.deviceRoiXText
                                        placeholderText: "X"
                                        horizontalAlignment: TextInput.AlignRight
                                        font.family: Theme.fontFamilyMono
                                        accessibleLabel: "ROI X"
                                        onTextEdited: {
                                            root.deviceRoiXText = text
                                            root.deviceBindingDirty = true
                                        }
                                    }
                                    FluentTextField {
                                        objectName: "calibrationDeviceRoiYField"
                                        Layout.preferredWidth: 52
                                        Layout.maximumWidth: 52
                                        Layout.preferredHeight: 30
                                        compact: true
                                        text: root.deviceRoiYText
                                        placeholderText: "Y"
                                        horizontalAlignment: TextInput.AlignRight
                                        font.family: Theme.fontFamilyMono
                                        accessibleLabel: "ROI Y"
                                        onTextEdited: {
                                            root.deviceRoiYText = text
                                            root.deviceBindingDirty = true
                                        }
                                    }
                                    FluentTextField {
                                        objectName: "calibrationDeviceRoiWidthField"
                                        Layout.preferredWidth: 58
                                        Layout.maximumWidth: 58
                                        Layout.preferredHeight: 30
                                        compact: true
                                        text: root.deviceRoiWidthText
                                        placeholderText: "W"
                                        horizontalAlignment: TextInput.AlignRight
                                        font.family: Theme.fontFamilyMono
                                        accessibleLabel: "ROI Width"
                                        onTextEdited: {
                                            root.deviceRoiWidthText = text
                                            root.deviceBindingDirty = true
                                        }
                                    }
                                    FluentTextField {
                                        objectName: "calibrationDeviceRoiHeightField"
                                        Layout.preferredWidth: 58
                                        Layout.maximumWidth: 58
                                        Layout.preferredHeight: 30
                                        compact: true
                                        text: root.deviceRoiHeightText
                                        placeholderText: "H"
                                        horizontalAlignment: TextInput.AlignRight
                                        font.family: Theme.fontFamilyMono
                                        accessibleLabel: "ROI Height"
                                        onTextEdited: {
                                            root.deviceRoiHeightText = text
                                            root.deviceBindingDirty = true
                                        }
                                    }
                                    Item { Layout.fillWidth: true }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8

                                    FluentButton {
                                        objectName: "calibrationValidateDeviceButton"
                                        compact: true
                                        iconName: "search"
                                        label: Language.text("检查设备匹配")
                                        available: root.profileExists
                                        onClicked: root.validateDeviceBinding()
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("分辨率与 ROI 变化会使旧核验失效")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMicro
                                        wrapMode: Text.Wrap
                                    }
                                }
                            }

                            FluentDetailSection {
                                Layout.bottomMargin: 8
                                title: Language.text("独立样本核验")
                                tagText: Language.english
                                         ? root.verificationHistoryRows.length
                                           + (root.verificationHistoryRows.length === 1
                                              ? " record" : " records")
                                         : root.verificationHistoryRows.length + " "
                                           + Language.text("条记录")
                                tagTone: root.productionReady ? "success" : "neutral"
                                contentSpacing: 7

                                Label {
                                    Layout.fillWidth: true
                                    text: Language.text("使用独立样本复测；记录误差与操作员后，当前标定版本才可投入生产。")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fontCaption
                                    wrapMode: Text.Wrap
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Label {
                                        Layout.preferredWidth: 68
                                        text: Language.text("核验误差")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }
                                    FluentTextField {
                                        objectName: "calibrationVerificationErrorField"
                                        Layout.preferredWidth: 96
                                        Layout.maximumWidth: 96
                                        Layout.preferredHeight: 30
                                        compact: true
                                        text: root.verificationErrorText
                                        placeholderText: "px"
                                        invalid: root.verificationErrorText.trim() !== ""
                                                 && !root.verificationInputValid
                                        horizontalAlignment: TextInput.AlignRight
                                        font.family: Theme.fontFamilyMono
                                        accessibleLabel: Language.text("核验误差 px")
                                        onTextEdited: root.verificationErrorText = text
                                    }
                                    Label {
                                        text: Language.text("px")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamilyMono
                                        font.pixelSize: Theme.fontCaption
                                    }
                                    Item { Layout.fillWidth: true }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Label {
                                        Layout.preferredWidth: 68
                                        text: Language.text("操作员")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }
                                    FluentTextField {
                                        objectName: "calibrationVerificationOperatorField"
                                        Layout.preferredWidth: 190
                                        Layout.maximumWidth: 190
                                        Layout.preferredHeight: 30
                                        compact: true
                                        text: root.verificationOperatorText
                                        placeholderText: Language.text("质量或调试人员")
                                        accessibleLabel: Language.text("核验操作员")
                                        onTextEdited: root.verificationOperatorText = text
                                    }
                                    Item { Layout.fillWidth: true }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Label {
                                        Layout.preferredWidth: 68
                                        text: Language.text("备注")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                    }
                                    FluentTextField {
                                        objectName: "calibrationVerificationNoteField"
                                        Layout.preferredWidth: 230
                                        Layout.maximumWidth: 230
                                        Layout.preferredHeight: 30
                                        compact: true
                                        text: root.verificationNoteText
                                        placeholderText: Language.text("样本编号、环境或复测说明")
                                        accessibleLabel: Language.text("核验备注")
                                        onTextEdited: root.verificationNoteText = text
                                    }
                                    Item { Layout.fillWidth: true }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8

                                    FluentCheckBox {
                                        objectName: "calibrationVerificationAcceptedCheck"
                                        text: Language.text("样本判定通过")
                                        checked: root.verificationAccepted
                                        onToggled: root.verificationAccepted = checked
                                    }
                                    Item { Layout.fillWidth: true }
                                    FluentButton {
                                        objectName: "calibrationRecordVerificationButton"
                                        compact: true
                                        kind: "primary"
                                        iconName: "check"
                                        label: Language.text("记录核验结果")
                                        available: root.canRecordVerification
                                        onClicked: root.recordSampleVerification()
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Label {
                                        Layout.fillWidth: true
                                        text: Language.text("核验历史")
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontCaption
                                        font.weight: Font.DemiBold
                                    }
                                    Label {
                                        visible: root.verificationHistoryRows.length === 0
                                        text: Language.text("暂无核验记录")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMicro
                                    }
                                }

                                ListView {
                                    id: verificationList
                                    objectName: "calibrationVerificationHistoryList"
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: Math.min(
                                                                164,
                                                                Math.max(
                                                                    0,
                                                                    root.verificationHistoryRows.length
                                                                    * 42))
                                    visible: root.verificationHistoryRows.length > 0
                                    clip: true
                                    spacing: 4
                                    model: root.verificationHistoryRows
                                    ScrollBar.vertical: FluentScrollBar { }

                                    delegate: Rectangle {
                                        id: verificationRow
                                        required property var modelData

                                        width: Math.max(0, ListView.view.width - 12)
                                        height: 38
                                        radius: Theme.controlRadius
                                        color: Theme.surface
                                        border.width: 1
                                        border.color: Theme.border

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 8
                                            anchors.rightMargin: 8
                                            spacing: 6

                                            FluentTag {
                                                text: verificationRow.modelData.accepted === true
                                                      ? Language.text("通过")
                                                      : Language.text("失败")
                                                tone: verificationRow.modelData.accepted === true
                                                      ? "success" : "danger"
                                            }
                                            Label {
                                                Layout.preferredWidth: 72
                                                text: Number(
                                                          verificationRow.modelData.error
                                                          || 0).toFixed(3) + " px"
                                                color: Theme.textPrimary
                                                font.family: Theme.fontFamilyMono
                                                font.pixelSize: Theme.fontCaption
                                                font.weight: Font.DemiBold
                                            }
                                            Label {
                                                Layout.fillWidth: true
                                                text: String(
                                                          verificationRow.modelData.verifiedBy
                                                          || "—")
                                                      + (String(
                                                             verificationRow.modelData.note
                                                             || "") !== ""
                                                         ? " · " + String(
                                                               verificationRow.modelData.note)
                                                         : "")
                                                color: Theme.textSecondary
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fontCaption
                                                elide: Text.ElideRight
                                            }
                                            Label {
                                                text: root.profileUpdatedText(
                                                          verificationRow.modelData.verifiedAt
                                                          || "")
                                                color: Theme.textMuted
                                                font.family: Theme.fontFamilyMono
                                                font.pixelSize: Theme.fontMicro
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    FluentFormFooter {
                        statusText: root.statusText !== "" ? Language.status(root.statusText) : ""
                        statusTone: "neutral"

                        FluentButton {
                            compact: true
                            kind: "primary"
                            label: Language.text("保存标定")
                            available: pointModel.count >= root.requiredPoints && !root.busy
                                       && !root.activeMappingError
                                       && root.profileName.trim() !== ""
                            onClicked: root.saveCalibration()
                        }
                    }
                }
            }
        }
    }
}
