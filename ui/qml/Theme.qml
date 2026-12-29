pragma Singleton

import QtQuick
import com.lcy.core
pragma ComponentBehavior: Bound

QtObject {
    id: root

    property bool darkMode: FileConfig.loadSetting("ui.theme") !== "light"
    readonly property var accentOptions: ["orange", "cyan", "blue", "green", "violet"]
    property string accentKey: {
        const stored = FileConfig.loadSetting("ui.accent")
        return accentOptions.indexOf(stored) >= 0 ? stored : "orange"
    }

    readonly property string fontFamily: {
        if (Qt.platform.os === "windows") return "Segoe UI Variable"
        if (Qt.platform.os === "osx") return "PingFang SC"
        if (Qt.platform.os === "linux") return "Noto Sans CJK SC"
        return "Sans Serif"
    }
    readonly property string fontFamilyMono: Qt.platform.os === "windows"
                                             ? "Cascadia Mono"
                                             : Qt.platform.os === "osx" ? "Menlo" : "Monospace"

    function setDarkMode(enabled) {
        darkMode = Boolean(enabled)
        return FileConfig.saveSetting("ui.theme", darkMode ? "dark" : "light") === true
    }

    function normalizeAccentKey(key) {
        const value = String(key || "")
        return accentOptions.indexOf(value) >= 0 ? value : "orange"
    }

    function accentPresetColor(key, dark) {
        const normalized = normalizeAccentKey(key)
        if (dark) {
            if (normalized === "cyan") return "#2fc7c2"
            if (normalized === "blue") return "#3b8dff"
            if (normalized === "green") return "#62cc63"
            if (normalized === "violet") return "#b384ff"
            return "#ff6b1a"
        }
        if (normalized === "cyan") return "#0a6a67"
        if (normalized === "blue") return "#1762c3"
        if (normalized === "green") return "#1e7b3b"
        if (normalized === "violet") return "#6a3ab3"
        return "#c4470b"
    }

    function accentPreview(key) {
        return accentPresetColor(key, darkMode)
    }

    function setAccent(key) {
        accentKey = normalizeAccentKey(key)
        return FileConfig.saveSetting("ui.accent", accentKey) === true
    }

    // Industrial Control Room token set: graphite surfaces split by crisp 1px
    // hairlines, safety-orange interaction, cyan telemetry, mono readings and
    // 1-2px hard corners. Light mode mirrors the same roles on warm
    // technical-paper neutrals; its accent is darkened so white label text
    // keeps AA contrast.
    readonly property color canvas: darkMode ? "#080b0c" : "#f1efe9"
    readonly property color canvasDeep: darkMode ? "#050707" : "#e8e5dd"
    readonly property color graphGrid: darkMode ? "#182126" : "#dcd8cf"
    readonly property color header: darkMode ? "#060909" : "#e9e6df"
    readonly property color panel: darkMode ? "#101518" : "#fbfaf7"
    readonly property color layer: darkMode ? "#151c20" : "#ffffff"
    readonly property color surface: darkMode ? "#0d1215" : "#f5f3ee"
    readonly property color surfaceSunken: darkMode ? "#050707" : "#e8e5dd"
    readonly property color surfaceAlt: darkMode ? "#151c20" : "#eeebe4"
    readonly property color surfaceMuted: darkMode ? "#1c252a" : "#e3dfd5"
    readonly property color surfaceRaised: darkMode ? "#151c20" : "#ffffff"
    readonly property color cardHover: darkMode ? "#182126" : "#f6f3ec"
    readonly property color input: darkMode ? "#0b1012" : "#ffffff"
    readonly property color editor: darkMode ? "#050707" : "#fcfbf8"
    readonly property color tableHeader: darkMode ? "#0d1215" : "#efede6"
    readonly property color tableRow: darkMode ? "#101518" : "#fbfaf7"
    readonly property color tableRowAlt: darkMode ? "#0d1215" : "#f5f3ee"
    readonly property color hover: darkMode ? "#151c20" : "#efede6"
    readonly property color navigationHover: darkMode ? "#101518" : "#efede6"
    readonly property color navigationSelected: Qt.rgba(accent.r, accent.g, accent.b,
                                                        darkMode ? 0.18 : 0.14)
    readonly property color pressed: darkMode ? "#1c252a" : "#e6e2d9"
    readonly property color selection: Qt.rgba(accent.r, accent.g, accent.b,
                                               darkMode ? 0.22 : 0.16)
    readonly property color control: darkMode ? "#0d1215" : "#fbfaf7"
    readonly property color controlHover: darkMode ? "#151c20" : "#f2efe8"
    readonly property color controlPressed: darkMode ? "#1c252a" : "#e8e4db"
    readonly property color border: darkMode ? "#283239" : "#d2cdc2"
    readonly property color line: border
    readonly property color lineSoft: darkMode ? "#1a2226" : "#e4e0d7"
    readonly property color borderStrong: darkMode ? "#44525a" : "#9a9386"
    readonly property color textPrimary: darkMode ? "#eef2f4" : "#1a1d1f"
    readonly property color textSecondary: darkMode ? "#b6c2c7" : "#41494d"
    readonly property color textMuted: darkMode ? "#7f8e95" : "#667176"
    readonly property color disabled: darkMode ? "#5d6b71" : "#9a9488"
    readonly property color disabledSurface: darkMode ? "#1a2226" : "#e0dcd3"
    // Interaction accent comes from one persisted preset. Dark presets use
    // dark label text; light presets are deliberately darkened so white labels
    // keep AA contrast. Telemetry cyan and semantic success/warning/danger
    // remain independent from the chosen accent.
    readonly property color textOnAccent: darkMode ? "#0a0c0d" : "#ffffff"
    readonly property color accent: accentPresetColor(accentKey, darkMode)
    readonly property color accentBright: darkMode ? Qt.lighter(accent, 1.14)
                                                   : Qt.darker(accent, 1.12)
    readonly property color accentHover: accentBright
    readonly property color accentPressed: darkMode ? Qt.darker(accent, 1.16)
                                                    : Qt.darker(accent, 1.28)
    readonly property color accentSoft: Qt.rgba(accent.r, accent.g, accent.b,
                                                darkMode ? 0.18 : 0.12)
    readonly property color accentTint: Qt.rgba(accent.r, accent.g, accent.b,
                                               darkMode ? 0.16 : 0.12)
    readonly property color accentLine: Qt.rgba(accent.r, accent.g, accent.b,
                                               darkMode ? 0.46 : 0.42)
    readonly property color data: darkMode ? "#52d5cf" : "#0b6f6c"
    readonly property color dataSoft: Qt.rgba(data.r, data.g, data.b,
                                              darkMode ? 0.10 : 0.09)
    readonly property color dataLine: Qt.rgba(data.r, data.g, data.b,
                                              darkMode ? 0.46 : 0.40)
    readonly property color success: darkMode ? "#73d86c" : "#217a3a"
    readonly property color successSoft: darkMode ? "#0e231b" : "#e2f1e3"
    readonly property color warning: darkMode ? "#f0c64b" : "#8a5b00"
    readonly property color warningSoft: darkMode ? "#2a2312" : "#faefd2"
    readonly property color danger: darkMode ? "#ff5a57" : "#b3261e"
    readonly property color dangerSoft: darkMode ? "#2b1618" : "#f9dfdb"
    readonly property color neutral: darkMode ? "#8f9ba1" : "#667176"
    readonly property color mediaBg: "#030505"
    readonly property color imageCanvas: darkMode ? "#050707" : "#e8e5dd"
    readonly property color imageCheckerA: darkMode ? "#0a0e10" : "#efede6"
    readonly property color imageCheckerB: darkMode ? "#0d1215" : "#f6f4ef"
    readonly property color overlay: darkMode ? "#b3050707" : "#8cffffff"

    // Kept for login atmosphere; the workspace itself uses flat surfaces.
    readonly property color heroStart: darkMode ? "#0a1012" : "#eef3f1"
    readonly property color heroMid: darkMode ? "#0c1518" : "#e7f0ee"
    readonly property color heroEnd: darkMode ? "#0e1315" : "#f2eee8"
    readonly property color auroraStart: darkMode ? "#1d4d55" : "#8ccfd0"
    readonly property color auroraMid: darkMode ? "#2a3138" : "#a6b8bd"
    readonly property color auroraEnd: darkMode ? "#4a2a18" : "#f0c1a2"

    // Hard-edge instrumentation: 1-2px corners everywhere; pills are reserved
    // for status labels.
    readonly property int radius: Theme.radiusXLarge
    readonly property int radiusSmall: 1
    readonly property int controlRadius: 2
    readonly property int radiusLarge: 2
    readonly property int radiusXLarge: 2
    readonly property int cardRadius: 2
    readonly property int heroRadius: 2
    readonly property int dialogRadius: 2

    readonly property int spacingXs: 4
    readonly property int spacingSm: 8
    readonly property int spacingMd: 12
    readonly property int spacingLg: 16
    readonly property int spacingXl: 24
    readonly property int spacingXxl: 32
    // 所有输入控件（单行/多行/数值/下拉）文字左内边距统一使用该值。
    readonly property int inputPaddingH: 10

    // 字段宽度阶梯：输入框宽度跟随内容长度，短值不允许撑满整行。
    // numeric 用于端口/从站/数量/地址/超时等数字；short 用于短枚举/编码；
    // medium 用于名称/ID/用户名；wide 用于主机/路径/长名称；单行字段默认
    // 不超过 fieldMax（说明、代码、搜索等确实需要通栏的场景除外）。
    readonly property int fieldNumericWidth: 88
    readonly property int fieldShortWidth: 128
    readonly property int fieldMediumWidth: 200
    readonly property int fieldWideWidth: 300
    readonly property int fieldMaxWidth: 360

    // Mission Control type ramp: 14px body, 12px tables/controls, 11px
    // metadata, 24px mono telemetry. Nothing falls below 11px.
    readonly property int fontMicro: 11
    readonly property int fontCaption: 11
    readonly property int fontTable: 12
    readonly property int fontControl: 13
    readonly property int fontBody: 14
    readonly property int fontBodyLarge: 14
    readonly property int fontSubtitle: 16
    readonly property int fontStat: 24
    readonly property int fontTitle: 20
    readonly property int fontPageTitle: 18
    readonly property int lineHeightBody: 20
    readonly property int lineHeightBodyLarge: 20

    // Motion ramp: hover/press 100, page/panel 180, progress 300.
    readonly property int durationFast: 100
    readonly property int durationNormal: 180
    readonly property int durationSlow: 300

    // 缓动曲线令牌：入场减速（OutCubic）、退场加速（InCubic）、
    // 位置类过渡用 Fluent 标准曲线 cubic-bezier(0.33, 0, 0.67, 1)。
    // 全库统一引用这里，不再各写 Easing.*。
    //
    // 注意：本机 Qt 6.10.3 的 easing 组只提供 bezierCurve（点数组），
    // 没有独立的 curveX1/curveY1/curveX2/curveY2 属性；写成对象形式
    // (Easing.BezierSpline { ... }) 会让引擎段错误，因此这里只存点数组。
    readonly property int easingStandard: Easing.BezierSpline
    readonly property var easingStandardCurve: [0.2, 0.0, 0.0, 1.0]
    readonly property var easingEnter: Easing.OutCubic
    readonly property var easingExit: Easing.InCubic
    readonly property var easingEmphasized: Easing.OutQuint
    // 循环类动效（呼吸、脉冲）的往复曲线：起止平滑，适合无缝循环。
    readonly property var easingPulse: Easing.InOutSine

    // 动效开关：用户关闭后所有过渡改为瞬时（倍率 0），而不是放慢，
    // 放慢会让界面显得卡顿。设置持久化到 ui.motionScale。
    property real motionScale: FileConfig.loadSetting("ui.motionScale") === "off"
                              ? 0.0 : 1.0

    function setMotionScale(enabled) {
        motionScale = enabled ? 1.0 : 0.0
        return FileConfig.saveSetting("ui.motionScale", enabled ? "on" : "off") === true
    }

    // 动效时长：按 motionScale 缩放，0 表示关闭动效。
    readonly property int motionFast: Math.round(durationFast * motionScale)
    readonly property int motionNormal: Math.round(durationNormal * motionScale)
    readonly property int motionSlow: Math.round(durationSlow * motionScale)
    readonly property bool motionEnabled: motionScale > 0.0

    // 循环动效周期：呼吸/脉冲类动画按此往复。关闭动效时给极短周期，
    // 让动画退化为静态，而不是继续长时间闪动。
    readonly property int motionPulseCycle: motionEnabled ? 900 : 1

    // Control-room focus: 1px canvas gap + 1px safety-orange hairline.
    readonly property int focusRingWidth: 1
    readonly property int focusRingInnerWidth: 1
    readonly property color focusRingOuter: accent
    readonly property color focusRingInner: canvas

    // Fluent elevation：页面卡片默认不投影，靠 border 与 surface 层级区分；
    // 只有浮层（弹窗、下拉、浮层卡片）才使用 shadow / shadowSoft。
    readonly property color shadow: darkMode ? "#b3000000" : "#2625324a"
    readonly property color shadowSoft: darkMode ? "#66000000" : "#1625324a"
    readonly property color shadowStrong: darkMode ? "#d9000000" : "#3336454f"
    readonly property int elevationCard: 2
    readonly property int elevationFlyout: 8
    readonly property int elevationOverlay: 24
    readonly property color scrollHandle: darkMode ? "#44525a" : "#9a9386"
    readonly property color scrollTrack: darkMode ? Qt.rgba(1, 1, 1, 8 / 255)
                                                   : Qt.rgba(0, 0, 0, 10 / 255)
    readonly property color scrollArrow: darkMode ? "#7f8e95" : "#667176"
}


