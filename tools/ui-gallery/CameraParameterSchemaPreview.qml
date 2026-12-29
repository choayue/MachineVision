import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.language
import com.lcy.theme
import "../../ui/qml/components"

Rectangle {
    id: preview

    width: 900
    height: 940
    color: Theme.canvas

    property var demoSchema: ({
        schemaVersion: 1,
        supported: true,
        id: "acme.industrial.camera",
        revision: 7,
        title: "工业相机参数",
        inferred: false,
        groups: [
            { id: "exposure", label: "曝光与增益", labelKey: "", order: 10, collapsedByDefault: false },
            { id: "image", label: "图像与 ROI", labelKey: "", order: 20, collapsedByDefault: false },
            { id: "device", label: "设备与触发（较长的分组名称用于验证自动换行与省略行为）", labelKey: "", order: 30, collapsedByDefault: false }
        ],
        parameters: [
            {
                key: "exposureTimeUs",
                type: "number",
                label: "曝光时间（超长标签用于验证两行换行、省略与完整提示）",
                description: "以微秒为单位，融合曝光与增益的联动约束。",
                unit: "µs",
                group: "exposure",
                order: 10,
                required: true,
                minimum: 1,
                maximum: 1000000,
                step: 10,
                decimals: 3,
                readOnly: false
            },
            {
                key: "gain",
                type: "number",
                label: "增益",
                description: "模拟增益，步进 0.1 dB。",
                unit: "dB",
                group: "exposure",
                order: 20,
                minimum: -24,
                maximum: 48,
                step: 0.1,
                decimals: 2,
                readOnly: false
            },
            {
                key: "frameRate",
                type: "number",
                label: "帧率",
                unit: "fps",
                group: "exposure",
                order: 30,
                minimum: 0.1,
                maximum: 240,
                step: 0.1,
                decimals: 1,
                readOnly: false
            },
            {
                key: "triggerEnabled",
                type: "boolean",
                label: "硬件触发",
                description: "关闭时使用连续采集。",
                group: "device",
                order: 40,
                readOnly: false
            },
            {
                key: "pixelFormat",
                type: "enum",
                label: "像素格式",
                description: "来自当前设备未识别的厂商值会保留原始线值。",
                group: "image",
                order: 50,
                options: [
                    { value: "Mono8", label: "Mono8 (单色 8 位)" },
                    { value: "RGB8Packed", label: "RGB8 (打包 24 位彩色，长选项标签)" },
                    { value: "BayerRG8", label: "BayerRG8 (去马赛克前原始格式，长选项标签)" }
                ],
                readOnly: false
            },
            {
                key: "width",
                type: "integer",
                label: "宽度",
                unit: "px",
                group: "image",
                order: 60,
                minimum: 64,
                maximum: 4096,
                step: 1,
                readOnly: false
            },
            {
                key: "height",
                type: "integer",
                label: "高度",
                unit: "px",
                group: "image",
                order: 70,
                minimum: 64,
                maximum: 4096,
                step: 1,
                readOnly: false
            },
            {
                key: "triggerSource",
                type: "string",
                label: "触发源标识",
                description: "例如 Line0；长度 0-32，仅允许字母、数字与下划线。",
                group: "device",
                order: 80,
                minLength: 0,
                maxLength: 32,
                pattern: "^[A-Za-z0-9_]*$",
                readOnly: false
            },
            {
                key: "serialNumber",
                type: "string",
                label: "设备序列号",
                group: "device",
                order: 90,
                readOnly: true
            },
            {
                key: "vendorBlob",
                type: "unsupported",
                label: "厂商扩展对象",
                description: "未知类型仅只读展示，原始值完整保留。",
                group: "device",
                order: 100,
                readOnly: true,
                readOnlyReason: "unsupportedType"
            },
            {
                key: "packetSize",
                type: "integer",
                label: "数据包大小",
                unit: "bytes",
                group: "device",
                order: 200,
                minimum: 1500,
                maximum: 16384,
                step: 8,
                advanced: true,
                readOnly: false
            },
            {
                key: "diagnosticsEnabled",
                type: "boolean",
                label: "启用采集诊断",
                group: "device",
                order: 210,
                advanced: true,
                readOnly: false
            }
        ],
        issues: []
    })

    property var demoValues: ({
        exposureTimeUs: 5000,
        gain: 100,
        frameRate: 30,
        triggerEnabled: true,
        pixelFormat: "VendorCustomFormat",
        width: 1280,
        height: 720,
        triggerSource: "Line0",
        serialNumber: "ACME-2026-0001",
        vendorBlob: { vendor: "acme", mode: "raw", nested: { revision: 3 } },
        packetSize: 8192,
        diagnosticsEnabled: false
    })

    property var demoFieldErrors: ({
        triggerSource: { code: "pattern", message: "Text does not match the required format" }
    })

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 20
        spacing: 12

        Label {
            text: Language.text("相机参数 Schema 预览")
            color: Theme.textPrimary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontTitle
            font.weight: Font.DemiBold
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            color: Theme.panel
            radius: Theme.cardRadius
            border.width: 1
            border.color: Theme.border

            ScrollView {
                id: scroll
                anchors.fill: parent
                anchors.margins: 12
                clip: true
                contentWidth: availableWidth
                ScrollBar.vertical: FluentScrollBar { }

                ColumnLayout {
                    width: Math.max(0, scroll.availableWidth - 10)
                    spacing: 10

                    Label {
                        Layout.fillWidth: true
                        text: Language.text("声明式 camera parameter schema：分组、类型、单位、只读、未知枚举与校验错误")
                        color: Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.Wrap
                    }

                    CameraParameterFormWidget {
                        id: formWidget
                        Layout.fillWidth: true
                        schema: preview.demoSchema
                        values: preview.demoValues
                        fieldErrors: preview.demoFieldErrors
                    }
                }
            }
        }
    }

    Component.onCompleted: {
        Qt.callLater(function() {
            formWidget.advancedExpanded = true
        })
    }
}
