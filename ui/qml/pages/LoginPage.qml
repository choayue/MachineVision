import QtQuick
import com.lcy.language
import com.lcy.theme
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.authManager
import "../components"
pragma ComponentBehavior: Bound

Item {
    id: root

    property string message: AuthManager.lastError
    property string messageSeverity: "error"
    readonly property bool passwordMode: AuthManager.authenticated
                                         && AuthManager.passwordChangeRequired

    // Split layout: the blueprint panel yields to the auth rail at narrow
    // widths so the form stays centred and readable on small windows.
    readonly property real railWidth: width >= 960 ? 448 : width
    readonly property real blueprintWidth: Math.max(0, width - railWidth)
    readonly property bool showBlueprint: blueprintWidth >= 500

    function setMessage(text, severity) {
        root.message = text
        root.messageSeverity = severity || "error"
    }

    function submit() {
        root.message = ""
        if (root.passwordMode) {
            if (newPasswordField.text !== confirmPasswordField.text) {
                root.setMessage("两次输入的新密码不一致")
                return
            }
            if (!AuthManager.changePassword(currentPasswordField.text,
                                            newPasswordField.text)) {
                root.setMessage(AuthManager.lastError)
                return
            }
            root.setMessage("密码已更新", "success")
            return
        }

        if (!AuthManager.login(usernameField.text, passwordField.text)) {
            root.setMessage(AuthManager.lastError)
            passwordField.text = ""
            passwordField.forceActiveFocus()
            return
        }

        if (AuthManager.passwordChangeRequired) {
            currentPasswordField.text = passwordField.text
            passwordField.text = ""
            newPasswordField.forceActiveFocus()
        }
    }

    function backToLogin() {
        root.message = ""
        AuthManager.logout()
    }

    function settleBlueprintMotion() {
        cardEnterAnimation.stop()
        blueprintEnterLift.y = 0
        blueprint.opacity = 1
        loginCard.opacity = 1
        loginCard.scale = 1
        blueprintScanBeam.opacity = 0
        blueprintScanBeam.y = 0
        blueprintSignalPulse.opacity = 0
        blueprintSignalPulseTravel.y = 0
        blueprint.capabilityPhase = 0
    }

    component LoginField: FluentTextField {
        Layout.fillWidth: true
        Layout.preferredHeight: 34
        font.pixelSize: Theme.fontBody
    }

    component FormLabel: Label {
        color: Theme.textSecondary
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontCaption
        font.weight: Font.Medium
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.canvasDeep
    }

    // ------------------------------------------------------------------
    // Left: industrial blueprint / vision backdrop
    // ------------------------------------------------------------------
    Item {
        id: blueprint
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: root.blueprintWidth
        visible: root.showBlueprint
        clip: true
        opacity: 0
        transform: Translate { id: blueprintEnterLift; y: 0 }

        readonly property real reticleSize: Math.min(width, height) * 0.36
        readonly property real reticleCenterY: height / 2
        readonly property real capabilityBusY: capabilityBlock.y
                                               + capabilityHeader.implicitHeight
                                               + capabilityBlock.spacing
        readonly property real scanTopY: Math.max(identityBlock.y + identityBlock.height,
                                                  legendBlock.y + legendBlock.height) + 48
        readonly property real scanBottomY: Math.max(scanTopY, capabilityBusY - 48)
        readonly property real scanBeamHeight: 80
        readonly property real scanStartBeamY: scanTopY - scanBeamHeight / 2
        readonly property real scanEndBeamY: scanBottomY - scanBeamHeight / 2
        readonly property real scanLineY: blueprintScanBeam.y + scanBeamHeight / 2
        readonly property real scanHitRadius: Math.max(24, reticleSize * 0.16)
        readonly property real scanHitProximity: {
            if (!Theme.motionEnabled || !blueprint.visible)
                return 0
            const distance = Math.abs(scanLineY - reticleCenterY)
            return Math.max(0, Math.min(1, 1 - distance / scanHitRadius))
        }
        readonly property real signalPulseTravel: Math.max(0, signalPath.height
                                                              - blueprintSignalPulse.height - 8)
        property real capabilityPhase: 0
        readonly property int capabilityActiveIndex: {
            if (!Theme.motionEnabled || !blueprint.visible)
                return -1
            // The rail starts aligned to a cell and is centered on the next cell
            // midpoint when phase crosses a half step. Switch emphasis there so
            // copy and rail never disagree for most of a cell traversal.
            return Math.min(3, Math.max(0, Math.floor(capabilityPhase + 0.5)))
        }
        readonly property real capabilityInspectionAlpha: {
            if (!Theme.motionEnabled || !blueprint.visible)
                return 0
            if (capabilityPhase <= 0 || capabilityPhase >= 4)
                return 0
            if (capabilityPhase < 0.25)
                return capabilityPhase / 0.25
            if (capabilityPhase > 3.5)
                return Math.max(0, (4 - capabilityPhase) / 0.5)
            return 1
        }

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.heroStart }
                GradientStop { position: 0.55; color: Theme.heroMid }
                GradientStop { position: 1.0; color: Theme.heroEnd }
            }
        }

        TechnicalGrid {
            anchors.fill: parent
            gridSize: 24
            majorEvery: 4
            showGrid: true
            showAxes: true
            showReticle: true
            showCornerMarks: true
            showRulers: true
            gridOpacity: 0.55
            reticleSize: blueprint.reticleSize
            reticleOpacity: 0.92
        }

        // Optical acquisition scan: above the grid, below all blueprint copy.
        Item {
            id: blueprintScanOverlay
            objectName: "blueprintScanOverlay"
            anchors.fill: parent
            visible: Theme.motionEnabled && blueprint.visible
            Accessible.ignored: true

            Item {
                id: blueprintScanBeam
                objectName: "blueprintScanBeam"
                x: 0
                y: 0
                width: blueprint.width
                height: blueprint.scanBeamHeight
                opacity: 0
                Accessible.ignored: true

                Rectangle {
                    anchors.fill: parent
                    gradient: Gradient {
                        GradientStop {
                            position: 0.0
                            color: Qt.rgba(Theme.data.r, Theme.data.g, Theme.data.b, 0.0)
                        }
                        GradientStop {
                            position: 0.5
                            color: Qt.rgba(Theme.data.r, Theme.data.g, Theme.data.b, 0.14)
                        }
                        GradientStop {
                            position: 1.0
                            color: Qt.rgba(Theme.data.r, Theme.data.g, Theme.data.b, 0.0)
                        }
                    }
                }

                Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    height: 1
                    color: Theme.data
                    opacity: 0.82
                }
            }
        }

        // Reticle hit ring: scale/opacity follow scan proximity; hidden at motion=0.
        Item {
            id: blueprintScanPulse
            objectName: "blueprintScanPulse"
            anchors.centerIn: parent
            width: blueprint.reticleSize * 1.06
            height: width
            visible: Theme.motionEnabled && blueprint.visible
            opacity: Theme.motionEnabled && blueprint.visible
                     ? 0.12 + blueprint.scanHitProximity * 0.83 : 0
            scale: 0.97 + blueprint.scanHitProximity * 0.09
            transformOrigin: Item.Center
            Accessible.ignored: true

            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: "transparent"
                border.width: 2
                border.color: Theme.accent
                antialiasing: true
            }
        }

        SequentialAnimation {
            id: blueprintScanCycle
            running: Theme.motionEnabled && blueprint.visible
            loops: Animation.Infinite

            PropertyAction { target: blueprintScanBeam; property: "opacity"; value: 0 }
            PropertyAction { target: blueprintScanBeam; property: "y"; value: blueprint.scanStartBeamY }

            ParallelAnimation {
                NumberAnimation {
                    target: blueprintScanBeam
                    property: "y"
                    from: blueprint.scanStartBeamY
                    to: blueprint.scanEndBeamY
                    duration: Theme.motionSlow * 11
                }
                SequentialAnimation {
                    NumberAnimation {
                        target: blueprintScanBeam
                        property: "opacity"
                        from: 0
                        to: 1
                        duration: Theme.motionSlow
                        easing.type: Theme.easingPulse
                    }
                    PauseAnimation {
                        duration: Theme.motionSlow * 10
                    }
                }
            }

            NumberAnimation {
                target: blueprintScanBeam
                property: "opacity"
                from: 1
                to: 0
                duration: Theme.motionSlow * 3
                easing.type: Theme.easingPulse
            }

            onRunningChanged: {
                if (!running) {
                    blueprintScanBeam.opacity = 0
                    blueprintScanBeam.y = 0
                }
            }
        }

        Rectangle {
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1
            color: Theme.border
        }

        // Typographic identity
        Column {
            id: identityBlock
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.leftMargin: 46
            anchors.topMargin: 40
            spacing: 12

            Row {
                spacing: 10

                Rectangle {
                    width: 7
                    height: 7
                    color: Theme.accent
                    anchors.verticalCenter: parent.verticalCenter
                }

                Label {
                    text: "MV-01 // " + Language.text("工业视觉控制站")
                    color: Theme.data
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: Theme.fontMicro
                    font.weight: Font.DemiBold
                    font.letterSpacing: 1.3
                }
            }

            Label {
                text: "MachineVision"
                color: Theme.textPrimary
                font.family: Theme.fontFamilyMono
                font.pixelSize: 44
                font.weight: Font.Bold
                font.letterSpacing: -1.0
            }

            Row {
                spacing: 12

                Rectangle {
                    width: 44
                    height: 2
                    color: Theme.accent
                    anchors.verticalCenter: parent.verticalCenter
                }

                Label {
                    text: Language.text("机器视觉与运动控制工作站")
                    color: Theme.textSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSubtitle
                    font.weight: Font.Medium
                }
            }
        }

        // Blueprint legend (optical / measurement cues, not live telemetry)
        Column {
            id: legendBlock
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.rightMargin: 46
            anchors.topMargin: 44
            spacing: 6

            Repeater {
                model: [
                    { key: "AXIS", value: "X · Y · θ" },
                    { key: "FOV", value: "FULL FRAME" },
                    { key: "SCALE", value: "1:1" },
                    { key: "GRID", value: "24 px" }
                ]

                Row {
                    id: cornerRow
                    required property var modelData
                    spacing: 12

                    Label {
                        width: 44
                        text: cornerRow.modelData.key
                        color: Theme.textMuted
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontMicro
                        font.letterSpacing: 1.0
                    }

                    Label {
                        text: cornerRow.modelData.value
                        color: Theme.textSecondary
                        font.family: Theme.fontFamilyMono
                        font.pixelSize: Theme.fontMicro
                        font.letterSpacing: 0.8
                    }
                }
            }
        }

        // Reticle bounds shared with the blueprint annotations
        Item {
            id: reticleBox
            anchors.centerIn: parent
            width: blueprint.reticleSize
            height: blueprint.reticleSize
        }

        Column {
            anchors.right: reticleBox.left
            anchors.rightMargin: Math.round(blueprint.reticleSize * 0.20) + 7
            anchors.verticalCenter: reticleBox.verticalCenter
            spacing: 5
            visible: reticleBox.x - 110 > 0

            Row {
                spacing: 7

                Rectangle {
                    width: 5
                    height: 5
                    color: Theme.data
                    anchors.verticalCenter: parent.verticalCenter
                }

                Label {
                    text: "OPTICAL AXIS"
                    color: Theme.data
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: Theme.fontMicro
                    font.weight: Font.DemiBold
                    font.letterSpacing: 1.1
                }
            }

            Label {
                text: "SCALE 1:1"
                color: Theme.textMuted
                font.family: Theme.fontFamilyMono
                font.pixelSize: Theme.fontMicro
                font.letterSpacing: 1.0
            }
        }

        Column {
            anchors.left: reticleBox.right
            anchors.leftMargin: Math.round(blueprint.reticleSize * 0.20) + 7
            anchors.verticalCenter: reticleBox.verticalCenter
            spacing: 5

            Row {
                spacing: 7

                Rectangle {
                    width: 5
                    height: 5
                    color: "transparent"
                    border.width: 1
                    border.color: Theme.data
                    anchors.verticalCenter: parent.verticalCenter
                }

                Label {
                    text: "RETICLE"
                    color: Theme.data
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: Theme.fontMicro
                    font.weight: Font.DemiBold
                    font.letterSpacing: 1.1
                }
            }

            Label {
                text: "0.00° // 1:1"
                color: Theme.textMuted
                font.family: Theme.fontFamilyMono
                font.pixelSize: Theme.fontMicro
                font.letterSpacing: 1.0
            }
        }

        // Signal path from the optical axis down to the capability channels
        Rectangle {
            id: signalPath
            x: Math.round(reticleBox.x + reticleBox.width / 2 - width / 2)
            y: reticleBox.y + reticleBox.height + 12
            width: 1
            height: Math.max(0, blueprint.capabilityBusY - y)
            color: Theme.dataLine
            opacity: 0.55
        }

        // Orange data pulse along the signal path; translate-only, hidden at motion=0.
        Rectangle {
            id: blueprintSignalPulse
            objectName: "blueprintSignalPulse"
            x: Math.round(blueprint.width / 2 - width / 2)
            y: signalPath.y
            width: 5
            height: 5
            color: Theme.accent
            visible: Theme.motionEnabled && blueprint.visible
            opacity: 0
            z: 1
            Accessible.ignored: true
            transform: Translate {
                id: blueprintSignalPulseTravel
                objectName: "blueprintSignalPulseTravel"
                y: 0
            }
        }

        SequentialAnimation {
            id: blueprintSignalPulseCycle
            running: Theme.motionEnabled && blueprint.visible
            loops: Animation.Infinite

            PropertyAction { target: blueprintSignalPulse; property: "opacity"; value: 0 }
            PropertyAction { target: blueprintSignalPulseTravel; property: "y"; value: 0 }

            ParallelAnimation {
                NumberAnimation {
                    target: blueprintSignalPulseTravel
                    property: "y"
                    from: 0
                    to: blueprint.signalPulseTravel
                    duration: Theme.motionSlow * 6
                }
                SequentialAnimation {
                    NumberAnimation {
                        target: blueprintSignalPulse
                        property: "opacity"
                        from: 0
                        to: 1
                        duration: Theme.motionFast
                    }
                    PauseAnimation {
                        duration: Theme.motionSlow * 4
                    }
                    NumberAnimation {
                        target: blueprintSignalPulse
                        property: "opacity"
                        from: 1
                        to: 0
                        duration: Theme.motionFast * 5
                    }
                }
            }

            PauseAnimation {
                duration: Theme.motionSlow * 2
            }

            onRunningChanged: {
                if (!running) {
                    blueprintSignalPulse.opacity = 0
                    blueprintSignalPulseTravel.y = 0
                }
            }
        }

        // Bus node where the optical axis feeds the capability channels
        Rectangle {
            x: Math.round(blueprint.width / 2 - width / 2)
            y: Math.round(blueprint.capabilityBusY - height / 2)
            width: 7
            height: 7
            color: Theme.data
            z: 2
        }

        Label {
            anchors.right: reticleBox.horizontalCenter
            anchors.rightMargin: 10
            anchors.top: reticleBox.bottom
            anchors.bottom: capabilityBlock.top
            verticalAlignment: Text.AlignVCenter
            text: Language.text("信号路径")
            color: Theme.data
            opacity: 0.78
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMicro
            font.letterSpacing: 1.0
        }

        // Capability readouts
        ColumnLayout {
            id: capabilityBlock
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.leftMargin: 46
            anchors.rightMargin: 46
            anchors.bottomMargin: 32
            spacing: 10

            RowLayout {
                id: capabilityHeader
                Layout.fillWidth: true
                spacing: 8

                Label {
                    text: Language.text("系统架构")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontMicro
                    font.letterSpacing: 1.0
                }

                Item { Layout.fillWidth: true }

                Label {
                    text: "04 CHANNELS"
                    color: Theme.textMuted
                    font.family: Theme.fontFamilyMono
                    font.pixelSize: Theme.fontMicro
                    font.letterSpacing: 1.0
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Theme.border
            }

            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: 50

                Item {
                    id: capabilityRow
                    anchors.fill: parent

                    Row {
                        anchors.fill: parent

                        Repeater {
                            model: [
                                { code: "01", label: "VISION", detail: "视觉检测与测量" },
                                { code: "02", label: "MOTION", detail: "轴控 · 点动 · 回零" },
                                { code: "03", label: "PLC", detail: "点位映射 · 状态机" },
                                { code: "04", label: "SCRIPT", detail: "脚本 · 流程编排" }
                            ]

                            Item {
                                id: capabilityCell
                                required property var modelData
                                required property int index
                                readonly property bool highlighted: Theme.motionEnabled
                                                                    && blueprint.visible
                                                                    && blueprint.capabilityActiveIndex === capabilityCell.index
                                                                    && blueprint.capabilityInspectionAlpha > 0
                                readonly property real contentOpacity: {
                                    if (!Theme.motionEnabled || !blueprint.visible)
                                        return 1
                                    const activeWeight = blueprint.capabilityActiveIndex === capabilityCell.index
                                                         ? blueprint.capabilityInspectionAlpha : 0
                                    return 0.68 + 0.32 * activeWeight
                                }
                                width: capabilityRow.width / 4
                                height: capabilityRow.height

                                Rectangle {
                                    visible: capabilityCell.index > 0
                                    x: 0
                                    y: 0
                                    width: 1
                                    height: parent.height
                                    color: Theme.border
                                }

                                Column {
                                    x: capabilityCell.index === 0 ? 0 : 14
                                    y: 0
                                    width: parent.width - x - (capabilityCell.index === 3 ? 0 : 12)
                                    spacing: 7
                                    opacity: capabilityCell.contentOpacity

                                    Row {
                                        spacing: 7

                                        Rectangle {
                                            width: 5
                                            height: 5
                                            color: capabilityCell.highlighted
                                                   ? Theme.accent : Theme.data
                                            anchors.verticalCenter: parent.verticalCenter

                                            Behavior on color {
                                                enabled: Theme.motionEnabled
                                                ColorAnimation {
                                                    duration: Theme.motionFast
                                                    easing.type: Theme.easingEnter
                                                }
                                            }
                                        }

                                        Label {
                                            text: capabilityCell.modelData.code
                                            color: capabilityCell.highlighted
                                                   ? Theme.accent : Theme.textMuted
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontMicro
                                            anchors.verticalCenter: parent.verticalCenter

                                            Behavior on color {
                                                enabled: Theme.motionEnabled
                                                ColorAnimation {
                                                    duration: Theme.motionFast
                                                    easing.type: Theme.easingEnter
                                                }
                                            }
                                        }

                                        Label {
                                            text: capabilityCell.modelData.label
                                            color: Theme.textPrimary
                                            font.family: Theme.fontFamilyMono
                                            font.pixelSize: Theme.fontTable
                                            font.weight: Font.DemiBold
                                            font.letterSpacing: 1.1
                                            anchors.verticalCenter: parent.verticalCenter
                                        }
                                    }

                                    Label {
                                        width: parent.width
                                        text: Language.text(capabilityCell.modelData.detail)
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMicro
                                        elide: Text.ElideRight
                                    }
                                }
                            }
                        }
                    }

                    // 2px inspection rail: phase drives Translate.x and both-end fades.
                    Rectangle {
                        id: blueprintCapabilityIndicator
                        objectName: "blueprintCapabilityIndicator"
                        width: capabilityRow.width / 4
                        height: 2
                        y: capabilityRow.height - height
                        color: Theme.accent
                        visible: Theme.motionEnabled && blueprint.visible
                        opacity: blueprint.capabilityInspectionAlpha
                        Accessible.ignored: true
                        transform: Translate {
                            objectName: "blueprintCapabilityTravel"
                            x: capabilityRow.width / 4 * blueprint.capabilityPhase
                        }
                    }
                }

            }
        }

        NumberAnimation {
            id: blueprintCapabilityInspection
            target: blueprint
            property: "capabilityPhase"
            from: 0
            to: 4
            duration: Theme.motionSlow * 16
            loops: Animation.Infinite
            running: Theme.motionEnabled && blueprint.visible

            onRunningChanged: {
                if (!running)
                    blueprint.capabilityPhase = 0
            }
        }
    }

    // ------------------------------------------------------------------
    // Right: authentication rail
    // ------------------------------------------------------------------
    Item {
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: root.railWidth

        Rectangle {
            anchors.fill: parent
            color: Theme.canvas
        }

        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1
            visible: root.showBlueprint
            color: Theme.border
        }

        Row {
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.rightMargin: 16
            anchors.topMargin: 14
            spacing: 6
            z: 4

            LanguageToggle {
                compact: true
                width: 70
            }
            FluentButton {
                objectName: "loginSettingsButton"
                compact: true
                kind: "subtle"
                width: Math.max(72, implicitWidth)
                label: Language.text("设置")
                iconName: "settings"
                onClicked: settingsDialog.open()
            }
        }

        Item {
            id: cardHost
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: railFooter.top
            anchors.topMargin: 54
            anchors.leftMargin: 28
            anchors.rightMargin: 28
            anchors.bottomMargin: 10

            Rectangle {
                id: loginCard
                anchors.horizontalCenter: parent.horizontalCenter
                y: Math.max(0, (cardHost.height - height) / 2)
                width: Math.min(408, cardHost.width)
                height: cardColumn.implicitHeight + 38
                radius: Theme.cardRadius
                color: Theme.panel
                border.width: 1
                border.color: Theme.border
                clip: true
                opacity: 0
                scale: 0.985
                transformOrigin: Item.Center

                Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    height: 2
                    color: Theme.accent
                }

                ColumnLayout {
                    id: cardColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.leftMargin: 24
                    anchors.rightMargin: 24
                    anchors.topMargin: 18
                    spacing: 12

                    // Instrument nameplate
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 9

                        Rectangle {
                            Layout.preferredWidth: 24
                            Layout.preferredHeight: 24
                            Layout.alignment: Qt.AlignVCenter
                            radius: Theme.radiusSmall
                            color: Theme.accent

                            Label {
                                anchors.centerIn: parent
                                text: "MV"
                                color: Theme.textOnAccent
                                font.family: Theme.fontFamilyMono
                                font.pixelSize: Theme.fontMicro
                                font.weight: Font.Bold
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: "MachineVision"
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSubtitle
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Label {
                            text: "AUTH // 01"
                            color: Theme.textMuted
                            font.family: Theme.fontFamilyMono
                            font.pixelSize: Theme.fontMicro
                            font.letterSpacing: 1.0
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.lineSoft
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        Label {
                            Layout.fillWidth: true
                            text: root.passwordMode
                                  ? Language.text("修改登录密码")
                                  : Language.text("操作员登录")
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontTitle
                            font.weight: Font.DemiBold
                            Accessible.role: Accessible.Heading
                        }

                        Label {
                            Layout.fillWidth: true
                            text: root.passwordMode
                                  ? Language.text("当前账号仍需修改临时密码，完成后才能进入工作区。")
                                  : Language.text("使用分配给你的账号进入设备。")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontCaption
                            lineHeight: 17
                            lineHeightMode: Text.FixedHeight
                            wrapMode: Text.Wrap
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: !root.passwordMode
                            spacing: 4

                            FormLabel { text: Language.text("用户名") }
                            LoginField {
                                id: usernameField
                                objectName: "loginUsernameField"
                                placeholderText: Language.text("请输入用户名")
                                text: "admin"
                                onAccepted: root.submit()
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: !root.passwordMode
                            spacing: 4

                            FormLabel { text: Language.text("密码") }
                            LoginField {
                                id: passwordField
                                objectName: "loginPasswordField"
                                placeholderText: Language.text("请输入密码")
                                echoMode: TextInput.Password
                                onAccepted: root.submit()
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: root.passwordMode
                            spacing: 4

                            FormLabel { text: Language.text("当前密码") }
                            LoginField {
                                id: currentPasswordField
                                objectName: "loginCurrentPasswordField"
                                placeholderText: Language.text("当前密码")
                                echoMode: TextInput.Password
                                onAccepted: root.submit()
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: root.passwordMode
                            spacing: 4

                            FormLabel { text: Language.text("新密码") }
                            LoginField {
                                id: newPasswordField
                                objectName: "loginNewPasswordField"
                                placeholderText: Language.text("至少 8 个字符")
                                echoMode: TextInput.Password
                                onAccepted: root.submit()
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: root.passwordMode
                            spacing: 4

                            FormLabel { text: Language.text("确认新密码") }
                            LoginField {
                                id: confirmPasswordField
                                objectName: "loginConfirmPasswordField"
                                placeholderText: Language.text("再次输入新密码")
                                echoMode: TextInput.Password
                                onAccepted: root.submit()
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        visible: root.message !== ""
                        spacing: 7

                        FluentIcon {
                            name: root.messageSeverity === "error" ? "error" : "check"
                            color: root.messageSeverity === "error"
                                   ? Theme.danger : Theme.success
                            Layout.preferredWidth: 14
                            Layout.preferredHeight: 14
                            Layout.alignment: Qt.AlignTop
                            Layout.topMargin: 2
                            Accessible.ignored: true
                        }
                        Label {
                            Layout.fillWidth: true
                            text: Language.status(root.message)
                            color: root.messageSeverity === "error"
                                   ? Theme.danger : Theme.success
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontTable
                            lineHeight: 18
                            lineHeightMode: Text.FixedHeight
                            wrapMode: Text.Wrap
                        }
                    }

                    FluentButton {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 40
                        Layout.topMargin: 2
                        label: root.passwordMode
                               ? Language.text("更新密码并进入")
                               : Language.text("登录")
                        iconName: "logout"
                        kind: "primary"
                        onClicked: root.submit()
                    }

                    FluentButton {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 32
                        visible: root.passwordMode
                        label: Language.text("返回登录")
                        kind: "subtle"
                        onClicked: root.backToLogin()
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        Layout.topMargin: 2
                        color: Theme.lineSoft
                    }

                    Label {
                        Layout.fillWidth: true
                        Layout.topMargin: -2
                        text: root.passwordMode
                              ? Language.text("账号：") + AuthManager.currentUsername
                              : Language.text("首次部署默认账号 admin / admin；首次登录必须改密（至少 8 位，不能再用 admin）。")
                        color: root.passwordMode ? Theme.textSecondary : Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMicro
                        lineHeight: 17
                        lineHeightMode: Text.FixedHeight
                        wrapMode: Text.Wrap
                    }
                }
            }
        }

        RowLayout {
            id: railFooter
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.leftMargin: 28
            anchors.rightMargin: 28
            anchors.bottomMargin: 18
            spacing: 8

            Rectangle {
                Layout.preferredWidth: 5
                Layout.preferredHeight: 5
                Layout.alignment: Qt.AlignVCenter
                color: Theme.data
            }

            Label {
                Layout.fillWidth: true
                text: Language.text("本地认证 · PBKDF2 哈希")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontMicro
                elide: Text.ElideRight
            }

            Label {
                text: "STATION 01"
                color: Theme.textMuted
                font.family: Theme.fontFamilyMono
                font.pixelSize: Theme.fontMicro
                font.letterSpacing: 1.0
            }
        }
    }

    SettingsDialog {
        id: settingsDialog
    }

    Connections {
        target: AuthManager
        function onLastErrorChanged() {
            if (!AuthManager.authenticated)
                root.message = AuthManager.lastError
        }
        function onSessionExpired() {
            root.message = "会话已超时，请重新登录"
        }
        function onSessionChanged() {
            if (!AuthManager.authenticated) {
                passwordField.text = ""
                currentPasswordField.text = ""
                newPasswordField.text = ""
                confirmPasswordField.text = ""
                usernameField.forceActiveFocus()
            }
        }
    }

    Connections {
        target: Theme
        function onMotionEnabledChanged() {
            if (!Theme.motionEnabled)
                root.settleBlueprintMotion()
        }
    }

    ParallelAnimation {
        id: cardEnterAnimation

        NumberAnimation {
            target: blueprint
            property: "opacity"
            from: 0
            to: 1
            duration: Theme.motionSlow + Theme.motionNormal
            easing.type: Theme.easingEmphasized
        }
        NumberAnimation {
            target: blueprintEnterLift
            property: "y"
            from: 8
            to: 0
            duration: Theme.motionSlow + Theme.motionNormal
            easing.type: Theme.easingEmphasized
        }
        NumberAnimation {
            target: loginCard
            property: "opacity"
            from: 0
            to: 1
            duration: Theme.motionNormal
            easing.type: Theme.easingEnter
        }
        NumberAnimation {
            target: loginCard
            property: "scale"
            from: 0.985
            to: 1
            duration: Theme.motionNormal
            easing.type: Theme.easingEnter
        }
    }

    Component.onCompleted: {
        if (Theme.motionEnabled)
            cardEnterAnimation.start()
        else
            root.settleBlueprintMotion()
        if (root.passwordMode)
            newPasswordField.forceActiveFocus()
        else
            usernameField.forceActiveFocus()
    }
}
