.pragma library

// 状态机文档层：在模型与 JSON 之间转换，并做结构校验。
// 页面通过 StateMachineDocuments.js 调用，保持 QML 只负责界面与交互。

// 校验当前模型：blocking=true 的问题会阻止保存/运行，其余只是提醒
function validateMachine(stateModel, transitionModel, initialId) {
        var issues = []
        if (stateModel.count === 0) {
            issues.push({ text: "没有状态节点", blocking: true })
            return issues
        }

        var ids = {}
        for (var i = 0; i < stateModel.count; ++i) {
            var state = stateModel.get(i)
            var id = String(state.stateId || "")
            if (id === "")
                issues.push({ text: "第 " + (i + 1) + " 个状态缺少 ID", blocking: true })
            else if (ids[id] === true)
                issues.push({ text: "状态 ID 重复：" + id, blocking: true })
            ids[id] = true
        }

        if (initialId === "" || ids[initialId] !== true)
            issues.push({ text: "初始状态不存在：" + (initialId === "" ? "（未设置）" : initialId),
                          blocking: true })

        // 层次状态：父状态必须存在、不能自引用/成环，初始子状态必须是直接子状态
        var parentOf = {}
        var childrenOf = {}
        for (var s = 0; s < stateModel.count; ++s) {
            var stateItem = stateModel.get(s)
            var parent = String(stateItem.parentId || "")
            parentOf[stateItem.stateId] = parent
            if (parent !== "") {
                if (parent === String(stateItem.stateId))
                    issues.push({ text: "状态「" + stateItem.stateId + "」不能以自身为父状态", blocking: true })
                else if (ids[parent] !== true)
                    issues.push({ text: "状态「" + stateItem.stateId + "」的父状态不存在：" + parent,
                                  blocking: true })
                else {
                    if (childrenOf[parent] === undefined)
                        childrenOf[parent] = []
                    childrenOf[parent].push(String(stateItem.stateId))
                }
            }
        }
        for (var c = 0; c < stateModel.count; ++c) {
            var childState = stateModel.get(c)
            var cursor = String(childState.stateId)
            var seen = {}
            while (parentOf[cursor] !== undefined && parentOf[cursor] !== "") {
                if (seen[cursor] === true) {
                    issues.push({ text: "状态层次存在循环：" + cursor, blocking: true })
                    break
                }
                seen[cursor] = true
                cursor = parentOf[cursor]
            }
            if (childState.parallel === true) {
                var directChildren = childrenOf[childState.stateId] || []
                if (directChildren.length === 0)
                    issues.push({ text: "并行状态「" + (childState.title || childState.stateId)
                                        + "」没有子状态", blocking: false })
                var scanStates = 0
                for (var ps = 0; ps < stateModel.count; ++ps) {
                    var candidate = stateModel.get(ps)
                    if (candidate.arrayEnabled !== true)
                        continue
                    var scanCursor = String(candidate.stateId)
                    var scanSeen = {}
                    var underParallel = (scanCursor === childState.stateId)
                    while (!underParallel && parentOf[scanCursor] !== undefined
                           && parentOf[scanCursor] !== "" && !scanSeen[scanCursor]) {
                        scanSeen[scanCursor] = true
                        scanCursor = parentOf[scanCursor]
                        if (scanCursor === childState.stateId)
                            underParallel = true
                    }
                    if (underParallel)
                        ++scanStates
                }
                if (scanStates > 1)
                    issues.push({ text: "并行状态「" + (childState.title || childState.stateId)
                                        + "」有多个阵列扫描，当前 Runner 不支持，请合并/移出并行",
                                  blocking: true })

                // 同一事件不能同时从并行状态的不同直接分支触发：当前只推进第一个分支
                var eventBranches = {}
                for (var pt = 0; pt < transitionModel.count; ++pt) {
                    var parallelTransition = transitionModel.get(pt)
                    var fromState = String(parallelTransition.fromState || "")
                    if (fromState === "*" || fromState === childState.stateId || fromState === "")
                        continue
                    var branchCursor = fromState
                    var branch = ""
                    var branchSeen = {}
                    while (parentOf[branchCursor] !== undefined
                           && parentOf[branchCursor] !== "" && !branchSeen[branchCursor]) {
                        if (parentOf[branchCursor] === childState.stateId) {
                            branch = branchCursor
                            break
                        }
                        branchSeen[branchCursor] = true
                        branchCursor = parentOf[branchCursor]
                    }
                    if (branch === "")
                        continue
                    var eventKey = String(parallelTransition.eventName || "")
                    if (eventKey === "")
                        continue
                    if (eventBranches[eventKey] === undefined)
                        eventBranches[eventKey] = {}
                    eventBranches[eventKey][branch] = true
                }
                for (var eventName in eventBranches) {
                    var branchCount = Object.keys(eventBranches[eventName]).length
                    if (branchCount > 1)
                        issues.push({ text: "并行状态「" + (childState.title || childState.stateId)
                                            + "」的事件 " + eventName
                                            + " 同时命中 " + branchCount
                                            + " 个分支，当前只推进第一个；请拆分事件或改用父状态迁移",
                                      blocking: true })
                }
            }
            var initialChild = String(childState.initialChildId || "")
            if (initialChild !== "") {
                var direct = childrenOf[childState.stateId] || []
                if (ids[initialChild] !== true || direct.indexOf(initialChild) < 0)
                    issues.push({ text: "状态「" + (childState.title || childState.stateId)
                                        + "」的初始子状态不是直接子状态：" + initialChild,
                                  blocking: true })
            }
        }

        var hasIncoming = {}
        var transitionGroups = {}
        for (var j = 0; j < transitionModel.count; ++j) {
            var transition = transitionModel.get(j)
            var from = String(transition.fromState || "")
            var to = String(transition.toState || "")
            if (from !== "*" && ids[from] !== true)
                issues.push({ text: "迁移 " + transition.transitionId + " 的起始状态不存在：" + from,
                              blocking: true })
            if (ids[to] !== true)
                issues.push({ text: "迁移 " + transition.transitionId + " 的目标状态不存在：" + to,
                              blocking: true })
            else
                hasIncoming[to] = true
            if (String(transition.eventName || "").trim() === "")
                issues.push({ text: "迁移 " + transition.transitionId + " 缺少事件名",
                              blocking: true })
            var groupKey = from + "\u0000" + String(transition.eventName || "").trim()
            if (transitionGroups[groupKey] === undefined)
                transitionGroups[groupKey] = { from: from, event: transition.eventName,
                                               ids: [], hasWildcard: false,
                                               hasSpecific: false }
            transitionGroups[groupKey].ids.push(transition.transitionId)
            if (from === "*")
                transitionGroups[groupKey].hasWildcard = true
            else
                transitionGroups[groupKey].hasSpecific = true
        }

        // 同一“起始状态 + 事件”出现多条迁移时按文档顺序/条件求值；
        // 通配迁移和具体迁移同时存在时具体迁移优先。这里提示，避免静默覆盖。
        for (var key in transitionGroups) {
            var group = transitionGroups[key]
            if (group.ids.length > 1 && group.from === "*") {
                issues.push({ text: "通配迁移事件重复：" + group.event + "（会按顺序尝试，建议合并）",
                              blocking: false })
            } else if (group.ids.length > 1) {
                issues.push({ text: "状态 " + group.from + " 的事件 " + group.event
                                    + " 有多条迁移，按顺序和条件求值",
                              blocking: false })
            }
            if (group.hasWildcard && group.hasSpecific) {
                issues.push({ text: "事件 " + group.event
                                    + " 同时存在具体迁移与通配迁移，具体迁移优先",
                              blocking: false })
            }
        }

        for (var k = 0; k < stateModel.count; ++k) {
            var item = stateModel.get(k)
            if (item.stateId !== initialId && hasIncoming[item.stateId] !== true)
                issues.push({ text: "状态「" + (item.title || item.stateId) + "」没有任何迁移指向，可能不可达",
                              blocking: false })
        }
        return issues
}

// 把模型导出为状态机文档（写入 JSON 文件 / 交给 Runner）
function machineDocument(stateModel, transitionModel, machineName, initialId, ioBindings,
                         ioOutputs, controlActions, cyclePolicy) {
        var states = []
        for (var i = 0; i < stateModel.count; ++i) {
            var state = stateModel.get(i)
            var arrayPoints = []
            var arrayLinks = []
            try { arrayPoints = JSON.parse(state.arrayPointsJson || "[]") } catch (error) { arrayPoints = [] }
            try { arrayLinks = JSON.parse(state.arrayLinksJson || "[]") } catch (error) { arrayLinks = [] }
            states.push({
                id: state.stateId,
                title: state.title,
                x: Math.round(state.nodeX),
                y: Math.round(state.nodeY),
                entryAction: state.entryAction,
                exitAction: state.exitAction,
                parentId: state.parentId || "",
                initialChildId: state.initialChildId || "",
                parallel: state.parallel === true,
                timeoutMs: Number(state.timeoutMs || 0),
                timeoutEvent: state.timeoutEvent || "",
                windowScriptIndex: Number(state.windowScriptIndex === undefined
                                          ? -1 : state.windowScriptIndex),
                windowScriptDoneEvent: state.windowScriptDoneEvent || "inspected",
                arrayScan: {
                    enabled: state.arrayEnabled,
                    startX: state.arrayStartX,
                    startY: state.arrayStartY,
                    startZ: state.arrayStartZ,
                    stepX: state.arrayStepX,
                    stepY: state.arrayStepY,
                    stepZ: state.arrayStepZ,
                    countX: state.arrayCountX,
                    countY: state.arrayCountY,
                    countZ: state.arrayCountZ,
                    settleMs: state.arraySettleMs,
                    moveAction: state.arrayMoveAction,
                    captureAction: state.arrayCaptureAction,
                    failurePolicy: state.arrayFailurePolicy,
                    imagePrefix: state.arrayImagePrefix,
                    points: arrayPoints,
                    links: arrayLinks
                }
            })
        }
        var transitions = []
        for (var j = 0; j < transitionModel.count; ++j) {
            var transition = transitionModel.get(j)
            transitions.push({
                id: transition.transitionId,
                from: transition.fromState,
                to: transition.toState,
                event: transition.eventName,
                condition: transition.condition,
                action: transition.action,
                // 画布上拖动连线中间段后的偏移量（仅影响布局，不影响执行）
                routeOffset: Number(transition.routeOffset || 0)
            })
        }
        var document = {
            version: 7,
            name: machineName,
            initialState: initialId,
            states: states,
            transitions: transitions,
            ioSignals: ioBindings,
            ioOutputs: ioOutputs || [],
            controlActions: controlActions || {}
        }
        if (cyclePolicy && typeof cyclePolicy === "object"
                && Object.keys(cyclePolicy).length > 0)
            document.cycle = cyclePolicy
        return document
}

// 把文档写回页面模型；只接受当前 schema 字段
// 只把 undefined/null 当缺失：x/y 为 0 是合法坐标
function numberOr(value, fallback) {
    return (value === undefined || value === null) ? fallback : Number(value)
}

function applyMachineDocument(page, document) {
        if (!document || typeof document !== "object")
            return false
        var machineIoBindings = document.ioSignals || []
        var machineIoOutputs = document.ioOutputs || []

        page.clearModel()
        page.machineName = document.name || "主流程"
        var states = document.states || []
        for (var i = 0; i < states.length; ++i) {
            var state = states[i]
            var scan = state.arrayScan || {}
            var scanStartX = numberOr(scan.startX, 0)
            var scanStartY = numberOr(scan.startY, 0)
            var scanStartZ = numberOr(scan.startZ, 0)
            var scanStepX = numberOr(scan.stepX, 10)
            var scanStepY = numberOr(scan.stepY, 10)
            var scanStepZ = numberOr(scan.stepZ, 10)
            var scanCountX = Math.max(1, Number(numberOr(scan.countX, 5)))
            var scanCountY = Math.max(1, Number(numberOr(scan.countY, 1)))
            var scanCountZ = Math.max(1, Number(numberOr(scan.countZ, 1)))
            var scanPoints = scan.points || []
            var scanLinks = scan.links || []
            var scanCaptureAction = scan.captureAction
            if (scanCaptureAction === undefined || scanCaptureAction === null)
                scanCaptureAction = page.defaultArrayCaptureAction()
            page.stateModelRef.append({
                stateId: state.id || ("state" + (i + 1)),
                title: state.title || state.name || ("状态 " + (i + 1)),
                nodeX: numberOr(state.x, 70 + ((i % 3) * 250)),
                nodeY: numberOr(state.y, 70 + (Math.floor(i / 3) * 150)),
                entryAction: state.entryAction || "",
                exitAction: state.exitAction || "",
                parentId: state.parentId || "",
                initialChildId: state.initialChildId || "",
                parallel: state.parallel === true,
                timeoutMs: numberOr(state.timeoutMs, 0),
                timeoutEvent: state.timeoutEvent || "",
                windowScriptIndex: numberOr(state.windowScriptIndex, -1),
                windowScriptDoneEvent: state.windowScriptDoneEvent || "inspected",
                arrayEnabled: scan.enabled === true,
                arrayStartX: scanStartX,
                arrayStartY: scanStartY,
                arrayStartZ: scanStartZ,
                arrayStepX: scanStepX,
                arrayStepY: scanStepY,
                arrayStepZ: scanStepZ,
                arrayCountX: scanCountX,
                arrayCountY: scanCountY,
                arrayCountZ: scanCountZ,
                arrayPointCount: scanPoints.length,
                arrayPointsJson: JSON.stringify(scanPoints),
                arrayLinksJson: JSON.stringify(scanLinks),
                arraySettleMs: Math.max(0, Number(scan.settleMs !== undefined ? scan.settleMs : 150)),
                arrayMoveAction: scan.moveAction || "",
                arrayCaptureAction: String(scanCaptureAction),
                arrayFailurePolicy: scan.failurePolicy || "continue",
                arrayImagePrefix: scan.imagePrefix || "capture"
            })
        }

        var transitions = document.transitions || []
        for (var j = 0; j < transitions.length; ++j) {
            var transition = transitions[j]
            var rawFrom = transition.from || ""
            var rawTo = transition.to || ""
            var fromId = page.resolveStateId(rawFrom)
            var toId = page.resolveStateId(rawTo)
            // 解析不到的状态保留原始值，让校验和界面能暴露悬空迁移而不是静默丢弃
            if (fromId === "" && toId === "" && rawFrom === "" && rawTo === "")
                continue
            page.transitionModelRef.append({
                transitionId: transition.id || ("transition" + (j + 1)),
                fromState: fromId !== "" ? fromId : String(rawFrom),
                toState: toId !== "" ? toId : String(rawTo),
                eventName: transition.event || "",
                condition: transition.condition || "",
                action: transition.action || "",
                routeOffset: Number(transition.routeOffset || 0)
            })
        }

        page.initialId = page.resolveStateId(document.initialState || "")
        if (page.initialId === "" && page.stateModelRef.count > 0)
            page.initialId = page.stateModelRef.get(0).stateId
        page.activeStateId = page.initialId
        page.selectedStateId = page.initialId
        page.selectedTransitionId = ""
        page.ioBindings = machineIoBindings
        page.ioOutputs = machineIoOutputs
        page.controlActions = document.controlActions || {}
        page.cyclePolicy = document.cycle && typeof document.cycle === "object"
                ? document.cycle : ({})
        if (page.ioRouter)
            page.ioRouter.setBindings(page.ioBindings)
        page.dirty = false
        page.revision += 1
        page.synchronizeRunner()
        return true
}
