import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import com.lcy.authManager
import com.lcy.core
pragma ComponentBehavior: Bound

Item {
    id: root
    objectName: "navigationSidebar"

    signal switchPage(int index)
    signal recipeSelected(string recipeId)

    property int currentPage: 0
    property string activeRecipeName: ""
    property string activeRecipeId: ""
    property var recipeManager: null
    property var productionStore: null
    property bool recipeSwitchEnabled: true
    property bool collapsed: FileConfig.loadSetting("ui.sidebarCollapsed") === "compact"

    readonly property int expandedWidth: 170
    readonly property int collapsedWidth: 64
    // 折叠/展开用动画宽度过渡，避免侧栏宽度瞬时跳变。
    property int animatedWidth: collapsed ? collapsedWidth : expandedWidth
    readonly property int preferredWidth: animatedWidth

    // 当前配方选择器：菜单高度封顶 420px（1080×680 下不越过底部区域），
    // 只有配方列表滚动，标题、空态与运行中原因保持固定。
    readonly property bool hasRecipeManager: recipeManager !== null
                                             && recipeManager !== undefined
    readonly property var availableRecipes: hasRecipeManager && recipeManager.recipes
                                            ? recipeManager.recipes : []
    readonly property int recipeCount: availableRecipes.length
    readonly property int recipeMenuHeaderHeight: 56
    readonly property int recipeMenuMaxHeight: 420
    readonly property int recipeListMaxHeight: Math.max(80, recipeMenuMaxHeight
                                                        - recipeMenuHeaderHeight - 1 - 12)
    readonly property int recipeListHeight: Math.max(0, Math.min(recipeCount * 44 - 2,
                                                                 recipeListMaxHeight))
    readonly property bool canOpenRecipes: canAccess("recipe.select")
    readonly property int currentRecipeIndex: {
        var recipes = availableRecipes
        for (var i = 0; i < recipes.length; ++i) {
            if (recipeIsCurrent(recipes[i]))
                return i
        }
        return -1
    }
    readonly property string recipeMenuStatusText: {
        if (!recipeSwitchEnabled)
            return Language.text("运行中不能切换配方")
        if (!hasRecipeManager)
            return Language.text("配方管理器不可用")
        if (recipeCount === 0)
            return canOpenRecipes
                    ? Language.text("在配方页创建并发布后可在此切换")
                    : Language.text("当前账号无权访问配方页")
        return Language.text("选择后立即应用")
    }
    readonly property string recipeTriggerTooltip: activeRecipeName === ""
                                                   ? Language.text("未载入配方")
                                                   : Language.text("配方：") + activeRecipeName

    Behavior on animatedWidth {
        NumberAnimation {
            duration: Theme.motionSlow
            easing.type: Theme.easingStandard
        }
    }

    onCollapsedChanged: {
        animatedWidth = collapsed ? collapsedWidth : expandedWidth
        Qt.callLater(root.ensureCurrentNavigationVisible)
    }
    onCurrentPageChanged: Qt.callLater(root.ensureCurrentNavigationVisible)
    onHeightChanged: Qt.callLater(root.ensureCurrentNavigationVisible)
    onNavigationGroupsChanged: Qt.callLater(root.ensureCurrentNavigationVisible)
    readonly property bool english: Language.english
    readonly property string accountName: Language.text(AuthManager.currentDisplayName || "")
    readonly property string accountRole: Language.text(AuthManager.currentRoleLabel || "")
    readonly property string accountText: accountName
                                             + (accountRole === "" ? "" : " · " + accountRole)
    readonly property bool databaseEnabled: productionStore ? productionStore.enabled === true : false
    readonly property bool databaseConnected: productionStore ? productionStore.connected === true : false
    readonly property bool databaseConnecting: productionStore ? productionStore.connecting === true : false
    readonly property int databasePending: productionStore ? Number(productionStore.pendingCount || 0) : 0
    readonly property string databaseStateText: {
        if (!productionStore)
            return Language.text("生产数据未启用")
        if (!databaseEnabled)
            return Language.text("生产数据关闭")
        if (databasePending > 0)
            return Language.text("待写入") + " " + databasePending
        if (databaseConnected)
            return Language.text("数据库已连接")
        if (databaseConnecting)
            return Language.text("数据库连接中")
        return Language.text("数据库离线")
    }
    readonly property color databaseStateColor: {
        if (!productionStore || !databaseEnabled)
            return Theme.textMuted
        if (databasePending > 0)
            return Theme.warning
        if (databaseConnected)
            return Theme.success
        if (databaseConnecting)
            return Theme.warning
        return Theme.danger
    }
    readonly property string databaseStateShape: {
        if (!productionStore || !databaseEnabled)
            return "offline"
        if (databasePending > 0 || databaseConnecting)
            return "busy"
        if (databaseConnected)
            return "run"
        return "offline"
    }
    readonly property string databaseTooltip: {
        if (!productionStore)
            return Language.text("生产数据未启用")
        var lines = [databaseStateText]
        var statusText = String(productionStore.statusText || "")
        if (statusText !== "") {
            var localizedStatus = Language.status(statusText)
            if (localizedStatus !== databaseStateText
                    && lines.indexOf(localizedStatus) < 0)
                lines.push(localizedStatus)
        }
        var lastError = String(productionStore.lastError || "")
        if (lastError !== "") {
            var localizedError = Language.status(lastError)
            if (lines.indexOf(localizedError) < 0)
                lines.push(localizedError)
        }
        return lines.join("\n")
    }
    readonly property var navigationGroups: [
        { title: Language.text("工作台"), items: [
            { key: "run", text: Language.text("运行"), icon: "run",
              capability: "", page: 0 }
        ]},
        { title: Language.text("生产"), items: [
            { key: "recipes", text: Language.text("配方"), icon: "recipes",
              capability: "recipe.select", page: 1 },
            { key: "dataQuery", text: Language.text("数据查询"), icon: "search",
              capability: "production.read", page: 12 }
        ]},
        { title: Language.text("设备"), items: [
            { key: "connections", text: Language.text("连接"), icon: "connections",
              capability: "connection.configure", page: 2 },
            { key: "cameras", text: Language.text("相机"), icon: "camera",
              capability: "camera.configure", page: 3 },
            { key: "calibration", text: Language.text("标定"), icon: "calibration",
              capability: "calibration.configure", page: 11 },
            { key: "motion", text: Language.text("运动"), icon: "motion",
              capability: "motion.configure", page: 4 },
            { key: "ioDebug", text: Language.text("IO 调试"), icon: "io",
              capability: "io.configure", page: 13 },
            { key: "imageBrowser", text: Language.text("图像浏览"), icon: "image",
              capability: "camera.configure", page: 14 }
        ]},
        { title: Language.text("开发"), items: [
            { key: "scripts", text: Language.text("脚本"), icon: "scripts",
              capability: "script.edit", page: 5 },
            { key: "stateMachine", text: Language.text("状态机"), icon: "state",
              capability: "stateMachine.edit", page: 6 },
            { key: "variables", text: Language.text("全局变量"), icon: "variables",
              capability: "variables.edit", page: 10 }
        ]},
        { title: Language.text("系统"), items: [
            { key: "plugins", text: Language.text("插件管理"), icon: "settings",
              capability: "camera.configure", page: 15 },
            { key: "database", text: Language.text("数据库"), icon: "database",
              capability: "database.configure", page: 7 },
            { key: "users", text: Language.text("用户"), icon: "users",
              capability: "users.manage", page: 8 },
            { key: "diagnostics", text: Language.text("诊断"), icon: "diagnostics",
              capability: "system.diagnose", page: 9 }
        ]}
    ]

    Component.onCompleted: Logger.setStatus("导航栏初始化完成")

    function canAccess(capability) {
        if (capability === undefined || capability === "")
            return true
        // 读取会话属性以建立响应式依赖：登录/切换账号后权限相关入口同步刷新。
        return AuthManager.authenticated
                && AuthManager.currentRoleId !== undefined
                && AuthManager.can(capability)
    }

    function accessibleItems(items) {
        var result = []
        for (var i = 0; i < items.length; ++i) {
            if (canAccess(items[i].capability))
                result.push(items[i])
        }
        return result
    }

    function findSelectedNavigationItem(item) {
        if (!item)
            return null
        if (String(item.objectName || "").indexOf("navigationItem_") === 0
                && item.selected === true)
            return item
        var itemChildren = item.children || []
        for (var i = 0; i < itemChildren.length; ++i) {
            var selected = findSelectedNavigationItem(itemChildren[i])
            if (selected)
                return selected
        }
        return null
    }

    function ensureCurrentNavigationVisible() {
        if (!navFlick || !navColumn || navFlick.height <= 0)
            return
        var target = findSelectedNavigationItem(navColumn)
        if (!target || target.height <= 0)
            return
        var top = target.mapToItem(navFlick.contentItem, 0, 0).y
        var margin = 6
        var nextY = navFlick.contentY
        var maxY = Math.max(0, navFlick.contentHeight - navFlick.height)
        if (top - margin < nextY)
            nextY = top - margin
        else if (top + target.height + margin > nextY + navFlick.height)
            nextY = top + target.height + margin - navFlick.height
        nextY = Math.max(0, Math.min(maxY, nextY))
        if (Math.abs(nextY - navFlick.contentY) > 0.5)
            navFlick.contentY = nextY
    }

    function activate(entry) {
        if (entry.page !== undefined)
            root.switchPage(Number(entry.page))
    }

    function toggleCollapsed() {
        collapsed = !collapsed
        FileConfig.saveSetting("ui.sidebarCollapsed", collapsed ? "compact" : "expanded")
    }

    function recipeIsCurrent(recipe) {
        if (!recipe)
            return false
        if (activeRecipeId !== "")
            return String(recipe.id || "") === activeRecipeId
        return activeRecipeName !== ""
                && String(recipe.name || "") === activeRecipeName
    }

    function openRecipeMenu() {
        recipeMenu.open()
    }

    function selectRecipeFromMenu(recipe) {
        if (!recipeSwitchEnabled || !recipe)
            return
        recipeMenu.close()
        recipeSelected(String(recipe.id || ""))
    }

    function activateCurrentRecipe() {
        if (!recipeSwitchEnabled)
            return
        var index = recipeList.currentIndex
        if (index < 0 || index >= availableRecipes.length)
            return
        selectRecipeFromMenu(availableRecipes[index])
    }

    function moveRecipeSelection(step) {
        if (!recipeList || recipeList.count === 0 || !recipeSwitchEnabled)
            return
        var next = recipeList.currentIndex
        if (next < 0)
            next = step > 0 ? 0 : recipeList.count - 1
        else
            next = (next + step + recipeList.count) % recipeList.count
        recipeList.currentIndex = next
        recipeList.positionViewAtIndex(next, ListView.Contain)
        recipeList.forceActiveFocus()
    }

    function goToRecipes() {
        if (!canOpenRecipes)
            return
        recipeMenu.close()
        switchPage(1)
    }

    component RecipeMenuItem: Rectangle {
        id: item

        property var recipe: null
        property bool current: false
        property bool switchable: true
        property bool keyboardFocused: false

        signal activated()

        readonly property string recipeId: item.recipe ? String(item.recipe.id || "") : ""
        readonly property string recipeName: item.recipe
                                             ? String(item.recipe.name || item.recipe.id || "")
                                             : ""
        readonly property bool published: String(item.recipe && item.recipe.status
                                                 ? item.recipe.status : "draft") === "published"
        readonly property color accentMuted: Qt.rgba(Theme.accent.r, Theme.accent.g,
                                                     Theme.accent.b, 0.52)

        objectName: "topBarRecipeItem_" + recipeId
        enabled: switchable
        width: 200
        height: 42
        radius: Theme.controlRadius
        color: !enabled
               ? (current ? Qt.rgba(Theme.navigationSelected.r, Theme.navigationSelected.g,
                                    Theme.navigationSelected.b,
                                    Theme.navigationSelected.a * 0.55) : "transparent")
               : itemMouse.containsMouse || keyboardFocused
                 ? (current ? Theme.accentSoft : Theme.hover)
                 : (current ? Theme.navigationSelected : "transparent")
        border.width: 1
        border.color: keyboardFocused && enabled ? Theme.accent : "transparent"

        Accessible.role: Accessible.MenuItem
        Accessible.name: (recipeName === "" ? Language.text("未命名配方") : recipeName)
                         + " · " + (published ? Language.text("已发布") : Language.text("草稿"))
        Accessible.description: current
                                ? Language.text("当前配方")
                                : (!enabled ? Language.text("运行中不能切换配方") : "")
        Accessible.checkable: true
        Accessible.checked: current
        Accessible.onPressAction: item.activate()

        Behavior on color { ColorAnimation { duration: Theme.motionFast } }
        Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

        function activate() {
            if (!enabled)
                return
            item.activated()
        }

        // 当前项唯一标记之一：左侧 2px 强调脊（另一个是右侧勾选）。
        Rectangle {
            objectName: "recipeItemCurrentSpine"
            visible: item.current
            x: 1
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.topMargin: 7
            anchors.bottomMargin: 7
            width: 2
            radius: 0
            color: item.enabled ? Theme.accent : item.accentMuted
            Accessible.ignored: true
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 10
            spacing: 8

            Label {
                objectName: "recipeItemName"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: item.recipeName === "" ? Language.text("未命名配方") : item.recipeName
                color: !item.enabled
                       ? (item.current ? Theme.textSecondary : Theme.textMuted)
                       : (item.current || itemMouse.containsMouse || item.keyboardFocused)
                         ? Theme.textPrimary : Theme.textSecondary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontControl
                font.weight: item.current ? Font.DemiBold : Font.Normal
                elide: Text.ElideRight
                Accessible.ignored: true

                Behavior on color { ColorAnimation { duration: Theme.motionFast } }
            }

            FluentTag {
                objectName: "recipeItemStatusTag"
                text: item.published ? Language.text("已发布") : Language.text("草稿")
                tone: item.enabled ? (item.published ? "success" : "warning") : "neutral"
                mono: false
                implicitHeight: 18
                Accessible.ignored: true
            }

            Item {
                Layout.preferredWidth: 14
                Layout.preferredHeight: 14
                Layout.alignment: Qt.AlignVCenter

                FluentIcon {
                    objectName: "recipeItemCurrentMark"
                    anchors.centerIn: parent
                    width: 13
                    height: 13
                    visible: item.current
                    name: "check"
                    color: item.enabled ? Theme.accentBright : item.accentMuted
                    Accessible.ignored: true
                }
            }
        }

        MouseArea {
            id: itemMouse
            anchors.fill: parent
            hoverEnabled: true
            enabled: item.enabled
            cursorShape: item.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: item.activate()
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.header

        Rectangle {
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1
            color: Theme.border
        }

        ColumnLayout {
            anchors.fill: parent
            spacing: 0

            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: 50

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: root.collapsed ? 0 : 8
                    anchors.rightMargin: root.collapsed ? 0 : 8
                    spacing: root.collapsed ? 0 : 6

                    Rectangle {
                        id: brandLogo
                        readonly property int badgeSize: root.collapsed ? 26 : 24
                        Layout.preferredWidth: badgeSize
                        Layout.minimumWidth: badgeSize
                        Layout.maximumWidth: badgeSize
                        Layout.preferredHeight: badgeSize
                        Layout.minimumHeight: badgeSize
                        Layout.maximumHeight: badgeSize
                        Layout.alignment: Qt.AlignVCenter
                        radius: Theme.radiusSmall
                        color: brandMouse.containsMouse ? Theme.accentHover : Theme.accent
                        border.width: 1
                        border.color: brandMouse.containsMouse ? Theme.accentHover : Theme.accentPressed

                        Behavior on color { ColorAnimation { duration: Theme.motionFast } }

                        Label {
                            anchors.centerIn: parent
                            text: "MV"
                            color: Theme.textOnAccent
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: root.collapsed ? 10 : 11
                            font.weight: Font.Bold
                            Accessible.ignored: true
                        }

                        MouseArea {
                            id: brandMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.switchPage(0)
                        }
                    }

                    Label {
                        visible: !root.collapsed
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.alignment: Qt.AlignVCenter
                        text: "MachineVision"
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTable
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.3
                        elide: Text.ElideRight
                    }

                    FluentButton {
                        objectName: "navigationSidebarToggle"
                        Layout.preferredWidth: 22
                        Layout.minimumWidth: 22
                        Layout.maximumWidth: 22
                        Layout.preferredHeight: 22
                        Layout.minimumHeight: 22
                        Layout.maximumHeight: 22
                        Layout.alignment: Qt.AlignVCenter
                        compact: true
                        kind: "subtle"
                        label: ""
                        iconName: root.collapsed ? "panelExpand" : "panelCollapse"
                        onClicked: root.toggleCollapsed()
                        ToolTip.visible: hovered
                        ToolTip.delay: 450
                        ToolTip.text: root.collapsed
                                      ? Language.text("展开导航栏")
                                      : Language.text("折叠导航栏")
                    }
                }

                ToolTip.visible: root.collapsed && brandMouse.containsMouse
                ToolTip.delay: 450
                ToolTip.text: Language.text("运行")
            }

            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: 42

                Item {
                    id: recipeSwitcher
                    objectName: "topBarRecipeSwitcher"
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    anchors.topMargin: 0
                    anchors.bottomMargin: 8

                    readonly property bool menuOpen: recipeMenu.visible
                    readonly property bool hovered: recipeMouse.containsMouse
                    readonly property bool pressed: recipeMouse.pressed || menuOpen
                    readonly property bool loaded: root.activeRecipeName !== ""
                    readonly property string displayName: loaded
                                                          ? root.activeRecipeName
                                                          : Language.text("未载入配方")

                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: Language.text("当前配方") + "：" + displayName
                    Accessible.description: root.recipeSwitchEnabled
                                            ? "" : Language.text("运行中不能切换配方")
                    Accessible.onPressAction: root.openRecipeMenu()

                    Keys.onReturnPressed: root.openRecipeMenu()
                    Keys.onEnterPressed: root.openRecipeMenu()
                    Keys.onSpacePressed: root.openRecipeMenu()
                    Keys.onUpPressed: root.openRecipeMenu()
                    Keys.onDownPressed: root.openRecipeMenu()

                    // 仪表盒底：石墨底 + 1px 细线 + 2px 硬角，不改变 34px 行高。
                    Rectangle {
                        id: recipeBox
                        anchors.fill: parent
                        radius: Theme.controlRadius
                        color: recipeSwitcher.pressed ? Theme.pressed
                               : recipeSwitcher.hovered ? Theme.cardHover : Theme.surface
                        border.width: 1
                        border.color: recipeSwitcher.menuOpen ? Theme.accentLine
                                      : recipeSwitcher.pressed
                                        ? Theme.accentLine
                                      : recipeSwitcher.hovered || recipeSwitcher.activeFocus
                                        ? Theme.borderStrong : Theme.border

                        Behavior on color { ColorAnimation { duration: Theme.motionFast } }
                        Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

                        // 左侧 2px 强调脊：已载入配方时为安全橙，空载时退为中性线。
                        Rectangle {
                            objectName: "topBarRecipeSpine"
                            x: 1
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.topMargin: 1
                            anchors.bottomMargin: 1
                            width: 2
                            color: recipeSwitcher.loaded ? Theme.accent : Theme.borderStrong

                            Behavior on color { ColorAnimation { duration: Theme.motionFast } }
                            Accessible.ignored: true
                        }
                    }

                    // 键盘焦点环：外 1px 安全橙 + 内 1px 画布间隔，深浅主题都清晰。
                    Rectangle {
                        objectName: "topBarRecipeFocusRing"
                        anchors.fill: parent
                        anchors.margins: -(Theme.focusRingWidth + 1)
                        radius: Theme.controlRadius + Theme.focusRingWidth + 1
                        color: "transparent"
                        visible: recipeSwitcher.activeFocus
                        border.width: Theme.focusRingWidth
                        border.color: Theme.focusRingOuter
                        Accessible.ignored: true
                    }
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: -1
                        radius: Theme.controlRadius + 1
                        color: "transparent"
                        visible: recipeSwitcher.activeFocus
                        border.width: Theme.focusRingInnerWidth
                        border.color: Theme.focusRingInner
                        Accessible.ignored: true
                    }

                    RowLayout {
                        visible: !root.collapsed
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 5
                        spacing: 4

                        Rectangle {
                            id: recipeIconBox
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 22
                            Layout.alignment: Qt.AlignVCenter
                            radius: Theme.radiusSmall
                            color: recipeSwitcher.menuOpen ? Theme.accentSoft : Theme.surfaceSunken
                            border.width: 1
                            border.color: recipeSwitcher.menuOpen ? Theme.accentLine : Theme.border

                            Behavior on color { ColorAnimation { duration: Theme.motionFast } }
                            Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

                            FluentIcon {
                                anchors.centerIn: parent
                                width: 14
                                height: 14
                                name: "recipes"
                                color: recipeSwitcher.loaded
                                       ? (recipeSwitcher.hovered || recipeSwitcher.menuOpen
                                          ? Theme.accentBright : Theme.textSecondary)
                                       : Theme.textMuted
                                Accessible.ignored: true
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 0

                            Label {
                                Layout.fillWidth: true
                                text: Language.text("当前配方")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMicro
                                font.weight: Font.Medium
                                font.letterSpacing: 0.2
                                elide: Text.ElideRight
                            }

                            Label {
                                id: recipeNameLabel
                                objectName: "topBarRecipeName"
                                Layout.fillWidth: true
                                text: recipeSwitcher.displayName
                                color: recipeSwitcher.loaded ? Theme.textPrimary : Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontTable
                                font.weight: recipeSwitcher.loaded ? Font.DemiBold : Font.Normal
                                elide: Text.ElideRight
                            }
                        }

                        Rectangle {
                            id: recipeChevronKey
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 22
                            Layout.alignment: Qt.AlignVCenter
                            radius: Theme.radiusSmall
                            color: recipeSwitcher.menuOpen ? Theme.accentSoft : Theme.surfaceSunken
                            border.width: 1
                            border.color: recipeSwitcher.menuOpen ? Theme.accentLine : Theme.border

                            Behavior on color { ColorAnimation { duration: Theme.motionFast } }
                            Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

                            FluentIcon {
                                objectName: "topBarRecipeChevron"
                                anchors.centerIn: parent
                                width: 11
                                height: 11
                                name: "chevronDown"
                                color: recipeSwitcher.menuOpen ? Theme.accentBright : Theme.textSecondary
                                rotation: recipeSwitcher.menuOpen ? 180 : 0

                                Behavior on rotation {
                                    NumberAnimation {
                                        duration: Theme.motionFast
                                        easing.type: Theme.easingEnter
                                    }
                                }
                                Accessible.ignored: true
                            }
                        }
                    }

                    // 折叠态：22px 方形图标容器 + 活动小标记，不挤压顶部折叠钮。
                    Item {
                        visible: root.collapsed
                        anchors.fill: parent

                        Rectangle {
                            id: collapsedRecipeIconBox
                            anchors.centerIn: parent
                            width: 22
                            height: 22
                            radius: Theme.radiusSmall
                            color: recipeSwitcher.menuOpen ? Theme.accentSoft : Theme.surfaceSunken
                            border.width: 1
                            border.color: recipeSwitcher.menuOpen ? Theme.accentLine : Theme.border

                            Behavior on color { ColorAnimation { duration: Theme.motionFast } }
                            Behavior on border.color { ColorAnimation { duration: Theme.motionFast } }

                            FluentIcon {
                                anchors.centerIn: parent
                                width: 13
                                height: 13
                                name: "recipes"
                                color: recipeSwitcher.loaded
                                       ? (recipeSwitcher.hovered || recipeSwitcher.menuOpen
                                          ? Theme.accentBright : Theme.textSecondary)
                                       : Theme.textMuted
                                Accessible.ignored: true
                            }

                            Rectangle {
                                objectName: "topBarRecipeActiveMark"
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.rightMargin: -3
                                anchors.topMargin: -3
                                width: 7
                                height: 7
                                radius: 3.5
                                color: recipeSwitcher.loaded ? Theme.accent : Theme.surface
                                border.width: 1
                                border.color: recipeSwitcher.loaded ? Theme.surface : Theme.borderStrong

                                Behavior on color { ColorAnimation { duration: Theme.motionFast } }
                                Accessible.ignored: true
                            }
                        }
                    }

                    MouseArea {
                        id: recipeMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onPressed: recipeSwitcher.forceActiveFocus()
                        onClicked: root.openRecipeMenu()
                    }

                    ToolTip.visible: (root.collapsed || recipeNameLabel.truncated)
                                     && (recipeMouse.containsMouse || recipeSwitcher.activeFocus)
                    ToolTip.delay: 450
                    ToolTip.text: root.recipeTriggerTooltip
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                Layout.leftMargin: 8
                Layout.rightMargin: 8
                color: Theme.border
            }

            Flickable {
                id: navFlick
                objectName: "navigationItemViewport"
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.topMargin: 4
                clip: true
                contentWidth: width
                contentHeight: navColumn.height + 8
                boundsBehavior: Flickable.StopAtBounds
                onHeightChanged: Qt.callLater(root.ensureCurrentNavigationVisible)

                ScrollBar.vertical: FluentScrollBar { }

                Column {
                    id: navColumn
                    x: 0
                    y: 2
                    width: navFlick.width
                    onHeightChanged: Qt.callLater(root.ensureCurrentNavigationVisible)

                    Repeater {
                        model: root.navigationGroups

                        Column {
                            id: navGroup
                            required property var modelData
                            required property int index
                            readonly property var visibleEntries: root.accessibleItems(modelData.items)

                            width: navColumn.width
                            spacing: root.collapsed ? 4 : 0
                            visible: visibleEntries.length > 0

                            Label {
                                visible: !root.collapsed
                                x: 8
                                width: Math.max(0, navGroup.width - 16)
                                height: visible ? 18 : 0
                                text: navGroup.modelData.title
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                font.weight: Font.DemiBold
                                font.letterSpacing: 1.0
                                verticalAlignment: Text.AlignVCenter
                                Accessible.role: Accessible.Heading
                                Accessible.name: text
                            }

                            Repeater {
                                model: navGroup.visibleEntries

                                NavigationItem {
                                    required property var modelData
                                    objectName: "navigationItem_" + modelData.key
                                    x: root.collapsed ? (parent.width - width) / 2 : 8
                                    width: root.collapsed ? 46 : Math.max(0, parent.width - 16)
                                    collapsed: root.collapsed
                                    selected: modelData.page !== undefined
                                              && root.currentPage === Number(modelData.page)
                                    iconName: modelData.icon
                                    label: modelData.text
                                    onActivated: root.activate(modelData)
                                }
                            }

                            Rectangle {
                                visible: root.collapsed && navGroup.index < root.navigationGroups.length - 1
                                x: 14
                                width: navGroup.width - 28
                                height: 1
                                color: Theme.border
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                Layout.leftMargin: 8
                Layout.rightMargin: 8
                color: Theme.border
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.leftMargin: root.collapsed ? 0 : 8
                Layout.rightMargin: root.collapsed ? 0 : 8
                Layout.topMargin: 4
                Layout.bottomMargin: 4
                spacing: 2

                Item {
                    id: databaseStatusRow
                    Layout.fillWidth: true
                    Layout.preferredHeight: 16

                    RowLayout {
                        visible: !root.collapsed
                        anchors.fill: parent
                        anchors.leftMargin: 2
                        anchors.rightMargin: 2
                        spacing: 5

                        FluentStateMark {
                            Layout.alignment: Qt.AlignVCenter
                            size: 8
                            status: root.databaseStateShape
                            color: root.databaseStateColor
                        }

                        Label {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.alignment: Qt.AlignVCenter
                            text: root.databaseStateText
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            elide: Text.ElideRight
                        }
                    }

                    FluentStateMark {
                        visible: root.collapsed
                        anchors.centerIn: parent
                        size: 8
                        status: root.databaseStateShape
                        color: root.databaseStateColor
                    }

                    MouseArea {
                        id: databaseStatusHover
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.NoButton
                        ToolTip.visible: containsMouse
                        ToolTip.delay: 450
                        ToolTip.text: root.databaseTooltip
                    }
                }

                Item {
                    id: accountRow
                    Layout.fillWidth: true
                    Layout.preferredHeight: 30

                    RowLayout {
                        visible: !root.collapsed
                        anchors.fill: parent
                        spacing: 5

                        Item {
                            Layout.preferredWidth: 16
                            Layout.preferredHeight: 16
                            Layout.alignment: Qt.AlignVCenter

                            FluentIcon {
                                anchors.centerIn: parent
                                width: 15
                                height: 15
                                name: "users"
                                color: Theme.textMuted
                                Accessible.ignored: true
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 0

                            Label {
                                Layout.fillWidth: true
                                text: root.accountName
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontTable
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                            }
                            Label {
                                Layout.fillWidth: true
                                visible: root.accountRole !== ""
                                text: root.accountRole
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontCaption
                                elide: Text.ElideRight
                            }
                        }
                    }

                    // 折叠态只保留居中的退出按钮，账号信息随 tooltip 展示
                    FluentButton {
                        visible: root.collapsed
                        anchors.centerIn: parent
                        width: 28
                        height: 28
                        compact: true
                        kind: "subtle"
                        label: ""
                        iconName: "logout"
                        onClicked: AuthManager.logout()
                        ToolTip.visible: hovered
                        ToolTip.delay: 450
                        ToolTip.text: root.accountText === ""
                                      ? Language.text("退出")
                                      : Language.text("退出") + " · " + root.accountText
                        Accessible.name: Language.text("退出")
                    }

                    MouseArea {
                        id: accountInfoHover
                        visible: !root.collapsed
                        anchors.fill: parent
                        z: -1
                        hoverEnabled: true
                        acceptedButtons: Qt.NoButton
                        ToolTip.visible: containsMouse && root.accountText !== ""
                        ToolTip.delay: 450
                        ToolTip.text: root.accountText
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: root.collapsed ? 3 : 0
                    Layout.rightMargin: root.collapsed ? 3 : 0
                    spacing: root.collapsed ? 2 : 4

                    FluentButton {
                        objectName: "navigationSettingsButton"
                        Layout.fillWidth: !root.collapsed
                        Layout.preferredWidth: root.collapsed ? 28 : -1
                        // 170px 侧栏下给设置按钮留足图标 + 文案宽度，避免被挤压省略
                        Layout.minimumWidth: root.collapsed ? 28 : 72
                        Layout.preferredHeight: 28
                        compact: true
                        kind: "subtle"
                        label: root.collapsed ? "" : Language.text("设置")
                        iconName: "settings"
                        onClicked: settingsDialog.open()
                        ToolTip.visible: hovered
                        ToolTip.delay: 450
                        ToolTip.text: Language.text("设置")
                        Accessible.name: Language.text("设置")
                    }

                    LanguageToggle {
                        Layout.preferredWidth: root.collapsed ? 28 : 44
                        Layout.minimumWidth: root.collapsed ? 28 : 0
                        Layout.preferredHeight: 28
                        compact: true
                        iconOnly: root.collapsed
                    }

                    FluentButton {
                        objectName: "navigationSignOutButton"
                        visible: !root.collapsed
                        Layout.preferredWidth: 28
                        Layout.minimumWidth: 28
                        Layout.maximumWidth: 28
                        Layout.preferredHeight: 28
                        compact: true
                        kind: "subtle"
                        label: ""
                        iconName: "logout"
                        onClicked: AuthManager.logout()
                        ToolTip.visible: hovered
                        ToolTip.delay: 450
                        ToolTip.text: root.accountText === ""
                                      ? Language.text("退出")
                                      : Language.text("退出") + " · " + root.accountText
                        Accessible.name: Language.text("退出")
                    }
                }
            }
        }
    }

    SettingsDialog {
        id: settingsDialog
    }

    Menu {
        id: recipeMenu
        objectName: "topBarRecipeMenu"
        width: 280
        x: root.collapsed ? root.width + 6 : 8
        y: 90
        padding: 0
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

        background: Rectangle {
            color: Theme.surfaceRaised
            radius: Theme.radiusXLarge
            border.width: 1
            border.color: Theme.borderStrong
        }

        onOpened: {
            if (root.recipeCount > 0) {
                recipeList.currentIndex = root.currentRecipeIndex >= 0
                                          ? root.currentRecipeIndex
                                          : (root.recipeSwitchEnabled ? 0 : -1)
                if (recipeList.currentIndex >= 0)
                    recipeList.positionViewAtIndex(recipeList.currentIndex, ListView.Contain)
                recipeList.forceActiveFocus()
            } else if (emptyActionButton.visible) {
                emptyActionButton.forceActiveFocus()
            }
        }

        // Esc 或任意方式关闭后把键盘焦点交还触发行，避免焦点落空。
        onClosed: recipeSwitcher.forceActiveFocus(Qt.BacktabFocusReason)

        contentItem: Column {
            spacing: 0

            // 固定标题区：标题 + 状态说明（运行中原因固定出现在第二行）。
            Item {
                width: parent.width
                height: root.recipeMenuHeaderHeight

                Column {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 3

                    RowLayout {
                        width: parent.width
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            text: Language.text("切换配方")
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontControl
                            font.weight: Font.DemiBold
                        }

                        Label {
                            objectName: "topBarRecipeMenuCount"
                            visible: root.hasRecipeManager && root.recipeCount > 0
                            text: root.recipeCount + " " + Language.text("个配方")
                            color: Theme.textMuted
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontCaption
                        }
                    }

                    RowLayout {
                        width: parent.width
                        spacing: 5

                        FluentIcon {
                            visible: !root.recipeSwitchEnabled
                            Layout.preferredWidth: 11
                            Layout.preferredHeight: 11
                            Layout.alignment: Qt.AlignVCenter
                            name: "warning"
                            color: Theme.warning
                            Accessible.ignored: true
                        }

                        Label {
                            id: recipeMenuStatusLabel
                            objectName: "topBarRecipeMenuStatus"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: root.recipeMenuStatusText
                            color: root.recipeSwitchEnabled ? Theme.textMuted : Theme.warning
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Theme.border
            }

            // 配方列表：仅此区域滚动，高度上限 351px。
            Item {
                visible: root.hasRecipeManager && root.recipeCount > 0
                width: parent.width
                height: visible ? root.recipeListHeight + 12 : 0

                ListView {
                    id: recipeList
                    objectName: "topBarRecipeList"
                    x: 6
                    y: 6
                    width: parent.width - 12
                    height: root.recipeListHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    spacing: 2
                    model: root.availableRecipes

                    ScrollBar.vertical: FluentScrollBar { }

                   Keys.onPressed: function(event) {
                        if (event.key === Qt.Key_Up) {
                            root.moveRecipeSelection(-1)
                            event.accepted = true
                        } else if (event.key === Qt.Key_Down) {
                            root.moveRecipeSelection(1)
                            event.accepted = true
                        } else if (event.key === Qt.Key_Return
                                   || event.key === Qt.Key_Enter
                                   || event.key === Qt.Key_Space) {
                            root.activateCurrentRecipe()
                            event.accepted = true
                        }
                    }

                    delegate: RecipeMenuItem {
                        required property var modelData
                        required property int index
                        width: ListView.view.width
                        recipe: modelData
                        current: index === root.currentRecipeIndex
                        switchable: root.recipeSwitchEnabled
                        keyboardFocused: recipeList.activeFocus
                                         && recipeList.currentIndex === index
                                         && root.recipeSwitchEnabled
                        onActivated: root.selectRecipeFromMenu(modelData)
                    }
                }
            }

            // 空态：固定不滚动；没有 recipeManager 时不显示跳转按钮。
            Item {
                visible: root.recipeCount === 0
                width: parent.width
                height: 176

                Column {
                    anchors.centerIn: parent
                    width: parent.width - 32
                    spacing: 8

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 32
                        height: 32
                        radius: Theme.radiusSmall
                        color: Theme.surfaceSunken
                        border.width: 1
                        border.color: Theme.border

                        FluentIcon {
                            anchors.centerIn: parent
                            width: 16
                            height: 16
                            name: root.hasRecipeManager ? "recipes" : "warning"
                            color: Theme.textMuted
                            Accessible.ignored: true
                        }
                    }

                    Label {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: root.hasRecipeManager
                              ? Language.text("还没有可用配方")
                              : Language.text("无法读取配方列表")
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontControl
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    Label {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: !root.hasRecipeManager
                              ? Language.text("配方管理器尚未就绪")
                              : root.canOpenRecipes
                                ? Language.text("前往配方页创建并发布第一个配方")
                                : Language.text("请联系管理员分配配方权限")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        lineHeight: Theme.lineHeightBody
                        lineHeightMode: Text.FixedHeight
                    }

                    FluentButton {
                        id: emptyActionButton
                        objectName: "topBarRecipeEmptyAction"
                        visible: root.hasRecipeManager && root.canOpenRecipes
                        anchors.horizontalCenter: parent.horizontalCenter
                        compact: true
                        kind: "primary"
                        iconName: "recipes"
                        label: Language.text("前往配方")
                        onClicked: root.goToRecipes()
                    }
                }
            }
        }
    }
}
