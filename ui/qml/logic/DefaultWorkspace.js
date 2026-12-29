.pragma library

var DEFAULT_PROFILE_NAME = "Default XY"
var DEFAULT_RECIPE_ID = "default-workspace"
var DEFAULT_WORKSPACE_VERSION = "5"
var DEFAULT_MACHINE_NAME = "单轴检测循环（运动状态机 + 图像窗口脚本）"

function quoted(value) {
    return JSON.stringify(String(value || ""))
}

function defaultActions() {
    return {
        wait: [
            "setStatus('等待启动：按启动按钮（modbus1 寄存器 0）或点击启动')",
            "log('等待启动：modbus1 寄存器 0 bit0（启动）')"
        ].join("\n"),
        move: [
            "clearInspectionItems()",
            "clearResults()",
            "setVerdict('')",
            "var moved = moveToPoint('photo')",
            "if (!moved || moved.ok !== true) {",
            "    var moveError = moved && (moved.error || moved.message)",
            "    throw new Error('移动到拍照位失败：' + (moveError || '未知错误'))",
            "}",
            "setResult('photoPosition', motionPositions()['X'])",
            "setStatus('已到达拍照位，等待图像窗口 1 执行视觉脚本')",
            "raiseEvent('moved')"
        ].join("\n"),
        inspect: [
            "setStatus('图像窗口脚本执行中：拍照 → 圆查找 → 直线查找')",
            "log('等待图像窗口脚本 1 完成视觉检测')"
        ].join("\n"),
        home: [
            "var moved = moveToPoint('home')",
            "if (!moved || moved.ok !== true) {",
            "    var moveError = moved && (moved.error || moved.message)",
            "    throw new Error('退回原点失败：' + (moveError || '未知错误'))",
            "}",
            "setResult('homePosition', motionPositions()['X'])",
            "setStatus('已退回原点，等待下一次启动')",
            "log('退回原点 X=' + motionPositions()['X'] + '，等待下一次启动')",
            "raiseEvent('homed')"
        ].join("\n")
    }
}

function defaultWindowScript(imageRoot) {
    var capturePath = String(imageRoot || "") + "/Inspection/capture.png"
    return [
        "var mode = typeof operationMode !== 'undefined'",
        "    ? String(operationMode) : 'production'",
        "if (typeof dryRun !== 'undefined' && dryRun === true) mode = 'dryRun'",
        "var outcome = { ok: false, operationMode: mode, imageOrigin: 'unknown',",
        "                originalImagePath: '', overlayImagePath: '', error: '' }",
        "clearInspectionItems()",
        "setVerdict('')",
        "if (mode === 'dryRun') {",
        "    outcome.ok = true",
        "    outcome.imageOrigin = 'dryRun'",
        "    setResult('operationMode', mode)",
        "    setResult('imageOrigin', 'dryRun')",
        "    setStatus('空跑：跳过拍照、圆查找与直线查找')",
        "    log('空跑：仅执行轴运动与 IO 流程')",
        "    outcome",
        "} else {",
        "    var image = capture('camera1')",
        "    var captureError = image && image.error ? String(image.error) : ''",
        "    if ((!image || image.ok === false || image.data === undefined)",
        "            && mode === 'debug') {",
        "        log('相机 camera1 不可用，调试模式改用默认检测样图')",
        "        image = loadImage(" + quoted(capturePath) + ")",
        "        if (image && image.data !== undefined) {",
        "            image.imageOrigin = 'sample'",
        "            captureError = ''",
        "        }",
        "    }",
        "    var origin = image && image.imageOrigin",
        "        ? String(image.imageOrigin) : 'unknown'",
        "    var originalPath = image && image.imagePath",
        "        ? String(image.imagePath) : ''",
        "    outcome.imageOrigin = origin",
        "    outcome.originalImagePath = originalPath",
        "    setResult('operationMode', mode)",
        "    setResult('imageOrigin', origin)",
        "    setResult('originalImagePath', originalPath)",
        "    if (!image || image.data === undefined || image.ok === false) {",
        "        var errorText = captureError || (mode === 'debug'",
        "            ? '采图失败：默认样图也不可用'",
        "            : '采图失败：生产模式禁止样图回退')",
        "        addInspectionItem('采集状态', mode === 'debug'",
        "            ? 'NG' : '采图失败', '', false)",
        "        setVerdict('ng')",
        "        setResult('inspectionOk', false)",
        "        setResult('captureError', errorText)",
        "        setStatus(mode === 'debug'",
        "            ? '采图失败 · NG' : '采图失败 · 生产模式禁止样图回退')",
        "        log(errorText)",
        "        outcome.error = errorText",
        "        outcome",
        "    } else {",
        "        var circle = findCircle(image, circleCaliper(240, 240, 80, 140, 60), 40)",
        "        var line = findLine(image, lineCaliper(430, 500, 860, 260, 36), 40)",
        "        var circleOk = circle && circle.ok === true",
        "        var lineOk = line && line.ok === true",
        "        var ok = circleOk && lineOk",
        "        addInspectionItem('圆半径', circleOk ? circle.radius.toFixed(2) : '--',",
        "                           'px', circleOk)",
        "        addInspectionItem('直线角度', lineOk ? line.angle.toFixed(2) : '--',",
        "                           'deg', lineOk)",
        "        if (circleOk) {",
        "            var mapped = mapPixel('Default XY', circle.cx, circle.cy)",
        "            if (mapped && mapped.ok === true)",
        "                addInspectionItem('圆心标定 X', mapped.x.toFixed(3), 'mm', true)",
        "        }",
        "        var marks = []",
        "        if (circleOk) {",
        "            marks.push({type: 'circle', cx: circle.cx, cy: circle.cy,",
        "                        radius: circle.radius})",
        "        }",
        "        if (lineOk) {",
        "            var radians = line.angle * Math.PI / 180",
        "            var dx = Math.cos(radians) * 220",
        "            var dy = Math.sin(radians) * 220",
        "            marks.push({type: 'line', x1: line.cx - dx, y1: line.cy - dy,",
        "                        x2: line.cx + dx, y2: line.cy + dy})",
        "        }",
        "        var overlay = showOverlay(image, marks)",
        "        outcome.overlayImagePath = overlay && overlay.imagePath",
        "            ? String(overlay.imagePath) : ''",
        "        setResult('overlayImagePath', outcome.overlayImagePath)",
        "        setResult('inspectionOk', ok)",
        "        setResult('circleRadius', circleOk ? circle.radius : -1)",
        "        setResult('lineAngle', lineOk ? line.angle : 0)",
        "        addInspectionItem('综合判定', ok ? 'OK' : 'NG', '', ok)",
        "        setVerdict(ok ? 'ok' : 'ng')",
        "        outcome.ok = ok",
        "        outcome.verdict = ok ? 'ok' : 'ng'",
        "        setStatus('检测完成：' + (ok ? 'OK' : 'NG'))",
        "        log('视觉检测完成：圆=' + (circleOk ? 'OK' : 'NG')",
        "            + '，直线=' + (lineOk ? 'OK' : 'NG'))",
        "        outcome",
        "    }",
        "}"
    ].join("\n")
}

function buildStateMachineDocument(imageRoot) {
    var actions = defaultActions()
    return {
        version: 6,
        name: DEFAULT_MACHINE_NAME,
        initialState: "wait",
        cycle: {
            enabled: true,
            startEvents: ["start"],
            inspectionCompleteEvents: ["inspected"],
            inspectionCompletedStates: ["home"],
            completeEnteredStates: ["wait"]
        },
        states: [
            { id: "wait", title: "等待启动", x: 70, y: 64,
              entryAction: actions.wait, exitAction: "",
              windowScriptIndex: -1, windowScriptDoneEvent: "inspected" },
            { id: "move", title: "进入拍照位", x: 300, y: 64,
              entryAction: actions.move, exitAction: "",
              windowScriptIndex: -1, windowScriptDoneEvent: "inspected" },
            { id: "inspect", title: "图像检测", x: 530, y: 64,
              entryAction: actions.inspect, exitAction: "",
              windowScriptIndex: 0, windowScriptDoneEvent: "inspected" },
            { id: "home", title: "退回原点", x: 760, y: 64,
              entryAction: actions.home, exitAction: "",
              windowScriptIndex: -1, windowScriptDoneEvent: "inspected" }
        ],
        transitions: [
            { id: "transition1", from: "wait", to: "move", event: "start", condition: "", action: "", routeOffset: 0 },
            { id: "transition2", from: "move", to: "inspect", event: "moved", condition: "", action: "", routeOffset: 0 },
            { id: "transition3", from: "inspect", to: "home", event: "inspected", condition: "", action: "", routeOffset: 0 },
            { id: "transition4", from: "home", to: "wait", event: "homed", condition: "", action: "", routeOffset: 0 }
        ],
        ioSignals: [
            {
                id: "start_button", name: "启动按钮", connection: "modbus1",
                semantic: "start", eventName: "start", address: 0, bit: 0,
                activeHigh: true, enabled: true, autoResume: false, autoReset: true
            },
            {
                id: "pause_button", name: "暂停按钮（可继续）", connection: "modbus1",
                semantic: "pause", eventName: "", address: 1, bit: 0,
                activeHigh: true, enabled: true, autoResume: false, autoReset: true
            },
            {
                id: "emergency_button", name: "急停按钮", connection: "modbus1",
                semantic: "stop", eventName: "", address: 2, bit: 0,
                activeHigh: true, enabled: true, autoResume: false, autoReset: true
            },
            {
                id: "result_ack", name: "结果确认", connection: "modbus1",
                semantic: "acknowledge", eventName: "", address: 3, bit: 0,
                activeHigh: true, enabled: true, autoResume: false, autoReset: true
            }
        ],
        ioOutputs: [],
        controlActions: {}
    }
}

function calibrationPoints() {
    var points = []
    for (var row = 0; row < 3; ++row) {
        for (var column = 0; column < 3; ++column) {
            var pixelX = 360 + column * 120
            var pixelY = 440 - row * 120
            points.push({
                pixelX: pixelX,
                pixelY: pixelY,
                rawPixelX: pixelX,
                rawPixelY: pixelY,
                machineX: column * 20,
                machineY: row * 20,
                machineR: 0
            })
        }
    }
    return points
}

function parseDocument(text) {
    if (!text)
        return null
    try {
        return JSON.parse(text)
    } catch (error) {
        return null
    }
}

function idsOf(items, key) {
    var result = []
    for (var i = 0; i < items.length; ++i)
        result.push(String(items[i][key] || ""))
    return result
}

function isLegacyBuiltInMachine(text) {
    var document = parseDocument(text)
    if (!document || document.name !== "单轴取图检测（IO 启动 + Modbus 回传）"
            || String(document.initialState || "") !== "wait")
        return false
    if (idsOf(document.states || [], "id").join(",") !== "wait,move,inspect,report,home")
        return false
    if (idsOf(document.transitions || [], "event").join(",")
            !== "start,moved,inspected,reported,homed")
        return false
    return idsOf(document.ioSignals || [], "semantic").join(",") === "start,pause,resume"
}

function isCurrentBuiltInMachine(text) {
    var document = parseDocument(text)
    if (!document || document.name !== DEFAULT_MACHINE_NAME
            || String(document.initialState || "") !== "wait")
        return false
    if (idsOf(document.states || [], "id").join(",")
            !== "wait,move,inspect,home")
        return false
    if (idsOf(document.transitions || [], "event").join(",")
            !== "start,moved,inspected,homed")
        return false
    var states = document.states || []
    if (Number(states[2].windowScriptIndex) !== 0
            || String(states[2].windowScriptDoneEvent || "") !== "inspected")
        return false
    var signals = document.ioSignals || []
    if (idsOf(signals, "semantic").join(",")
            !== "start,pause,stop,acknowledge")
        return false
    var cycle = document.cycle || {}
    return signals.length === 4
            && Number(signals[0].address) === 0
            && Number(signals[1].address) === 1
            && Number(signals[2].address) === 2
            && Number(signals[3].address) === 3
            && cycle.enabled === true
            && (cycle.startEvents || []).indexOf("start") >= 0
            && (cycle.inspectionCompletedStates || []).indexOf("home") >= 0
            && (cycle.completeEnteredStates || []).indexOf("wait") >= 0
}

function isV4BuiltInMachine(text) {
    var document = parseDocument(text)
    if (!document || document.name !== DEFAULT_MACHINE_NAME
            || String(document.initialState || "") !== "wait")
        return false
    if (idsOf(document.states || [], "id").join(",")
            !== "wait,move,inspect,home")
        return false
    if (idsOf(document.transitions || [], "event").join(",")
            !== "start,moved,inspected,homed")
        return false
    var states = document.states || []
    if (Number(states[2].windowScriptIndex) !== 0
            || String(states[2].windowScriptDoneEvent || "") !== "inspected")
        return false
    var signals = document.ioSignals || []
    if (idsOf(signals, "semantic").join(",") !== "start,pause,stop")
        return false
    var cycle = document.cycle || {}
    return signals.length === 3
            && Number(signals[0].address) === 0
            && Number(signals[1].address) === 1
            && Number(signals[2].address) === 2
            && cycle.enabled === true
            && (cycle.startEvents || []).indexOf("start") >= 0
            && (cycle.inspectionCompletedStates || []).indexOf("home") >= 0
            && (cycle.completeEnteredStates || []).indexOf("wait") >= 0
}

function isV3BuiltInMachine(text) {
    var document = parseDocument(text)
    if (!document || document.name !== DEFAULT_MACHINE_NAME
            || String(document.initialState || "") !== "wait")
        return false
    if (idsOf(document.states || [], "id").join(",")
            !== "wait,move,inspect,home")
        return false
    if (idsOf(document.transitions || [], "event").join(",")
            !== "start,moved,inspected,homed")
        return false
    var states = document.states || []
    if (Number(states[2].windowScriptIndex) !== 0
            || String(states[2].windowScriptDoneEvent || "") !== "inspected")
        return false
    var signals = document.ioSignals || []
    return idsOf(signals, "semantic").join(",") === "start,pause,stop"
            && signals.length === 3
            && Number(signals[0].address) === 0
            && Number(signals[1].address) === 1
            && Number(signals[2].address) === 2
            && (!document.cycle || document.cycle.enabled !== true)
}

function isV2BuiltInMachine(text) {
    var document = parseDocument(text)
    if (!document
            || document.name !== "单轴拍照检测循环（拍照 → 圆 → 直线 → 退回）"
            || String(document.initialState || "") !== "wait")
        return false
    if (idsOf(document.states || [], "id").join(",")
            !== "wait,move,capture,circle,line,home")
        return false
    if (idsOf(document.transitions || [], "event").join(",")
            !== "start,moved,captured,circleDone,lineDone,homed")
        return false
    var signals = document.ioSignals || []
    if (idsOf(signals, "semantic").join(",") !== "start,pause,stop"
            || signals.length !== 3
            || Number(signals[0].address) !== 0
            || Number(signals[1].address) !== 1
            || Number(signals[2].address) !== 2)
        return false
    var states = document.states || []
    var captureAction = String(states[2].entryAction || "")
    var circleAction = String(states[3].entryAction || "")
    var lineAction = String(states[4].entryAction || "")
    var homeAction = String(states[5].entryAction || "")
    return captureAction.indexOf("capture('camera1')") >= 0
            && captureAction.indexOf("capture.png") >= 0
            && captureAction.indexOf("raiseEvent('captured')") >= 0
            && circleAction.indexOf("findCircle(") >= 0
            && circleAction.indexOf("raiseEvent('circleDone')") >= 0
            && lineAction.indexOf("findLine(") >= 0
            && lineAction.indexOf("raiseEvent('lineDone')") >= 0
            && homeAction.indexOf("moveToPoint('home')") >= 0
            && homeAction.indexOf("raiseEvent('homed')") >= 0
}

function isPreviousDefaultWorkspace(text) {
    var document = parseDocument(text)
    if (!document || document.name !== "单轴双图检测（直线 + 圆 + 九点标定）"
            || String(document.initialState || "") !== "wait")
        return false
    if (idsOf(document.states || [], "id").join(",")
            !== "wait,move,line,circle,report,home")
        return false
    if (idsOf(document.transitions || [], "event").join(",")
            !== "start,moved,lineDone,circleDone,reported,homed")
        return false
    var signals = document.ioSignals || []
    if (idsOf(signals, "semantic").join(",") !== "start,pause,stop"
            || signals.length !== 3
            || Number(signals[0].address) !== 0
            || Number(signals[1].address) !== 1
            || Number(signals[2].address) !== 2)
        return false
    var actions = []
    for (var i = 0; i < document.states.length; ++i)
        actions.push(String(document.states[i].entryAction || ""))
    return actions[0].indexOf("getResult('inspectionOk')") >= 0
            && actions[1].indexOf("moveToPoint('photo')") >= 0
            && actions[2].indexOf("lineCaliper(150, 450, 810, 210, 36)") >= 0
            && actions[3].indexOf("circleCaliper(480, 320, 90, 150, 60)") >= 0
            && actions[4].indexOf("setVerdict(ok ? 'ok' : 'ng')") >= 0
            && actions[5].indexOf("moveToPoint('home')") >= 0
}

function defaultLayout() {
    return {
        mode: "freeform",
        columns: 1,
        windowCount: 1,
        rowSpacing: 8,
        columnSpacing: 8,
        widgets: [
            { id: 1, type: "image", title: "检测结果", x: 12, y: 12, width: 720, height: 420, imageIndex: 0 }
        ]
    }
}

function applyDefaultLayout(context) {
    if (!context.runPage)
        return
    context.runPage.applyLayoutConfiguration(defaultLayout())
    context.runPage.defaultDashboardAutoFit = true
    context.runPage.fitDefaultDashboardToSurface()
}

function isPreviousDefaultLayout(layout) {
    if (!layout || !layout.widgets || layout.widgets.length !== 2)
        return false
    return String(layout.widgets[0].title || "") === "直线查找"
            && String(layout.widgets[1].title || "") === "圆查找"
}

function isPreviousDefaultAxis(axis) {
    return String(axis.id || "").toUpperCase() === "X"
            && axis.simulate === true
            && String(axis.connectionName || "") === ""
            && Number(axis.positionRegister) === 100
            && Number(axis.commandRegister) === 200
            && Number(axis.doneRegister) === 300
            && Number(axis.feedbackRegister) === -1
}

function upgradeDefaultAxis(context) {
    if (!context.motionManager)
        return
    var axes = context.motionManager.axes || []
    if (axes.length !== 1 || !isPreviousDefaultAxis(axes[0]))
        return
    var axis = axes[0]
    axis.simulate = false
    axis.connectionName = "modbus1"
    axis.ip = "127.0.0.1"
    axis.port = 15020
    axis.feedbackRegister = 100
    context.motionManager.saveConfiguration([axis], context.motionManager.points || [])
}

function saveDefaultRecipe(context, fileConfig, logger) {
    if (!context.recipeManager || !context.captureConfiguration)
        return true
    var recipeId = context.recipeManager.saveRecipe(
                DEFAULT_RECIPE_ID, "默认配置", "DEMO-001",
                "单轴进出、启动/暂停/急停 IO；视觉检测由运行页图像窗口脚本执行。",
                context.captureConfiguration())
    if (recipeId === "" || !context.recipeManager.publishRecipe(recipeId)) {
        logger.logError("默认工作区初始化失败：默认配方无法保存或发布 - "
                        + (context.recipeManager.lastError || ""))
        return false
    }
    return true
}

function writeDefaultWorkspace(context, fileConfig, logger, upgrade) {
    var imageRoot = fileConfig.ensureDefaultSampleImages()
    if (imageRoot === "") {
        logger.logError("默认工作区初始化失败：无法生成样例图片")
        return false
    }

    if (!upgrade) {
        applyDefaultLayout(context)
        var axes = context.motionManager && context.motionManager.axes
                ? context.motionManager.axes : []
        var selectedAxis = null
        for (var axisIndex = 0; axisIndex < axes.length; ++axisIndex) {
            if (String(axes[axisIndex].id || "").toUpperCase() === "X") {
                selectedAxis = axes[axisIndex]
                break
            }
        }
        if (!selectedAxis && axes.length > 0)
            selectedAxis = axes[0]
        if (context.motionManager && selectedAxis) {
            context.motionManager.saveConfiguration([selectedAxis],
                                                     context.motionManager.points || [])
        }
    } else {
        upgradeDefaultAxis(context)
        var layout = context.runPage ? context.runPage.layoutConfiguration() : null
        if (!layout || !layout.widgets || layout.widgets.length === 0
                || isPreviousDefaultLayout(layout))
            applyDefaultLayout(context)
    }

    var previousAlgo0 = String(fileConfig.loadSetting("Algo0") || "")
            .trim().replace(/(?:\.js)+$/i, "")
    var scriptName = "default_inspect"
    if (previousAlgo0 !== scriptName
            && fileConfig.readFile(fileConfig.scriptDir() + "/" + scriptName + ".js") !== "") {
        // 不覆盖同名用户文件；换一个空名字再绑定新出厂脚本。
        var suffix = 3
        do {
            scriptName = "default_inspect_v" + suffix
            suffix += 1
        } while (fileConfig.readFile(fileConfig.scriptDir() + "/" + scriptName + ".js") !== "")
    }
    var scriptPath = fileConfig.scriptDir() + "/" + scriptName + ".js"
    if (fileConfig.readFile(scriptPath) === ""
            && !fileConfig.writeFile(scriptPath, defaultWindowScript(imageRoot))) {
        logger.logError("默认工作区初始化失败：图像窗口脚本写入失败")
        return false
    }
    var previousAlgo0Exists = previousAlgo0 !== ""
            && fileConfig.readFile(fileConfig.scriptDir() + "/" + previousAlgo0 + ".js") !== ""
    var builtInAlgo0 = previousAlgo0 === "" || previousAlgo0 === scriptName
            || previousAlgo0 === "default_inspect"
            || previousAlgo0 === "default_line_find"
            || previousAlgo0 === "default_circle_find"
            || !previousAlgo0Exists
    if ((!upgrade || builtInAlgo0)
            && !fileConfig.saveSetting("Algo0", scriptName)) {
        logger.logError("默认工作区初始化失败：无法绑定图像窗口脚本")
        return false
    }
    var previousAlgo1 = String(fileConfig.loadSetting("Algo1") || "")
            .trim().replace(/(?:\.js)+$/i, "")
    if (previousAlgo1 === "default_circle_find"
            && !fileConfig.saveSetting("Algo1", "")) {
        logger.logError("默认工作区初始化失败：无法清理旧图像窗口脚本绑定")
        return false
    }

    if (context.algorithmManager && !upgrade) {
        while (context.algorithmManager.algorithmCount > 0)
            context.algorithmManager.removeAlgorithmAt(0)
        context.algorithmManager.createAlgorithm("直线查找", "lineFind", {
            caliper: { x1: 430, y1: 500, x2: 860, y2: 260, width: 36 },
            gradientThreshold: 40
        })
        context.algorithmManager.createAlgorithm("圆查找", "circleFind", {
            caliper: { cx: 240, cy: 240, innerRadius: 80, outerRadius: 140, width: 60 },
            gradientThreshold: 40
        })
    }

    if (context.calibrationManager && !upgrade) {
        var calibrationRoot = imageRoot + "/Calibration"
        var mapping = { x: "X", y: "", r: "", invertX: false, invertY: false, invertR: false }
        if (!context.calibrationManager.saveProfileForModeWithMapping(
                    DEFAULT_PROFILE_NAME, "offline", calibrationPoints(), 960, 640,
                    "affine9", mapping)) {
            logger.logError("默认工作区初始化失败：九点标定保存失败 - "
                            + (context.calibrationManager.lastError || ""))
            return false
        }
        fileConfig.saveSetting("calibration.imageDir", calibrationRoot)
        if (context.calibrationPage) {
            context.calibrationPage.imageDirectory = calibrationRoot
            context.calibrationPage.refreshLocalImages()
            context.calibrationPage.profileName = DEFAULT_PROFILE_NAME
            context.calibrationPage.loadProfileByName()
        }
    }

    var document = buildStateMachineDocument(imageRoot)
    if (!fileConfig.writeFile(context.stateMachinePage.machinePath(),
                              JSON.stringify(document, null, 2))) {
        logger.logError("默认工作区初始化失败：状态机写入失败")
        return false
    }
    if (!context.stateMachinePage.loadMachine()) {
        logger.logError("默认工作区初始化失败：默认状态机无法载入")
        return false
    }

    if (typeof context.configureDefaultHandshake === "function"
            && !context.configureDefaultHandshake()) {
        logger.logError("默认工作区初始化失败：PLC 工位握手配置无效")
        return false
    }
    if (!saveDefaultRecipe(context, fileConfig, logger))
        return false
    if (!fileConfig.saveSetting("default.workspace.seeded", DEFAULT_WORKSPACE_VERSION)) {
        logger.logError("默认工作区初始化失败：无法保存初始化标记")
        return false
    }
    logger.setStatus(upgrade
                     ? "默认工作区已升级：视觉检测已迁移到图像窗口脚本"
                     : "默认工作区已创建：运动状态机 + 图像窗口脚本")
    return true
}

function seedWorkspace(context, fileConfig, logger) {
    if (!context || !fileConfig)
        return false
    var seededVersion = fileConfig.loadSetting("default.workspace.seeded")
    if (seededVersion === DEFAULT_WORKSPACE_VERSION)
        return false

    var existingMachine = context.stateMachinePage
            ? fileConfig.readFile(context.stateMachinePage.machinePath()) : ""
    var previousDefault = isPreviousDefaultWorkspace(existingMachine)
    var previousV2 = isV2BuiltInMachine(existingMachine)
    var previousV3 = isV3BuiltInMachine(existingMachine)
    var previousV4 = isV4BuiltInMachine(existingMachine)
    var hasPreviousSeed = seededVersion === "1" || seededVersion === "2"
            || seededVersion === "3" || seededVersion === "4"

    if (hasPreviousSeed && context.preserveExistingWorkspace === true
            && (previousDefault || previousV2 || previousV3 || previousV4)) {
        return writeDefaultWorkspace(context, fileConfig, logger, true)
    }
    if (context.preserveExistingWorkspace === true) {
        logger.logInfo("检测到已有工作区配置，保留用户文件，不生成默认配置")
        return false
    }
    if (existingMachine !== ""
            && !isLegacyBuiltInMachine(existingMachine)
            && !isCurrentBuiltInMachine(existingMachine)
            && !previousDefault
            && !previousV2
            && !previousV3
            && !previousV4) {
        logger.logInfo("检测到自定义状态机，保留用户文件，不生成默认配置")
        return false
    }
    return writeDefaultWorkspace(context, fileConfig, logger, false)
}
