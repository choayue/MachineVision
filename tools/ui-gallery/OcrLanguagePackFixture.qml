import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import com.lcy.theme
import "../../ui/qml/dialogs"

// OCR 语言包管理器弹窗的 uiShot 渲染夹具。
// 使用假的 OcrLanguagePackManager（state/savePolicyPatch/requestPreview/...），
// 不依赖真实证书、Tesseract 或本机目录，用来检查深/浅色、中/英文与窄屏滚动。
Item {
    id: fixture

    width: 1280
    height: 820

    // preview | blocked | policy
    property string mode: "preview"

    readonly property string packageDirectory:
        "/media/ocr-packs/com.example.asset-ocr-3.2.0"

    readonly property var policyData: ({
        schemaVersion: 1,
        revision: "12",
        sources: [
            {
                id: "factory-usb",
                label: "Factory USB drop",
                kind: "localDirectory",
                rootPath: "/media/ocr-packs",
                enabled: true,
                trustedKeyIds: ["release-2026", "ops-2025"],
                metadata: { site: "line-a", owner: "metrology" },
                retentionHint: { keepGenerations: 3 }
            },
            {
                id: "shared-share",
                label: "Shared staging share",
                kind: "localDirectory",
                rootPath: "/srv/ocr-staging",
                enabled: false,
                trustedKeyIds: ["ops-2025"],
                metadata: { site: "line-b" }
            }
        ],
        trustedKeys: [
            {
                id: "release-2026",
                label: "Release signing key 2026",
                publicKey: "-----BEGIN PUBLIC KEY-----\nMCowBQYDK2VwAyEAVte7Y2F0Y2gta2V5LXJlbGVhc2UtMjAyNg==\n-----END PUBLIC KEY-----",
                enabled: true,
                fingerprint: "8f3a4c1d9e2b7a60",
                metadata: { owner: "security", rotation: "annual" },
                approvalTicket: "CHG-2026-0412"
            },
            {
                id: "ops-2025",
                label: "Operations legacy key",
                publicKey: "-----BEGIN PUBLIC KEY-----\nMCowBQYDK2VwAyEAb3BzLWxlZ2FjeS1rZXktMjAyNQ==\n-----END PUBLIC KEY-----",
                enabled: true,
                fingerprint: "5b21e8c0a4d97f33",
                metadata: { owner: "operations" }
            }
        ],
        limits: {
            maxEntries: 64,
            maxFileBytes: 4194304,
            maxPackageBytes: 33554432,
            maxGenerations: 3
        },
        metadata: { site: "suzhou-line-1" },
        deploymentChannel: "offline-usb"
    })

    readonly property var installedData: [
        {
            language: "eng",
            packageId: "org.example.tessdata.base",
            release: "1.0.0",
            signerKeyId: "release-2026",
            signerFingerprint: "8f3a4c1d9e2b7a60",
            sha256: "1a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d6e7f809",
            size: 4118320,
            inherited: false
        },
        {
            language: "chi_sim",
            packageId: "com.example.asset-ocr",
            release: "3.1.0",
            signerKeyId: "release-2026",
            signerFingerprint: "8f3a4c1d9e2b7a60",
            sha256: "9f8e7d6c5b4a39281706f5e4d3c2b1a09f8e7d6c5b4a39281706f5e4d3c2b1a0",
            size: 25640000,
            inherited: false
        },
        {
            language: "zz_custom-ocr",
            packageId: "com.ops.custom-ocr",
            release: "0.9.1",
            signerKeyId: "ops-2025",
            signerFingerprint: "5b21e8c0a4d97f33",
            sha256: "c0ffee11223344556677889900aabbccddeeff00112233445566778899aabbcc",
            size: 102400,
            inherited: false
        }
    ]

    readonly property var stateData: ({
        ok: true,
        available: true,
        verificationAvailable: true,
        tesseractAvailable: true,
        storageDirectory: "/var/lib/machinevision/ocr/packs",
        policyPath: "/var/lib/machinevision/ocr/packs/policy.json",
        activePath: "/var/lib/machinevision/ocr/packs/active.json",
        dataPath: "/var/lib/machinevision/ocr/packs/generations/g-7/traineddata",
        policyRevision: "12",
        activeRevision: "7",
        managed: true,
        unavailableReason: "",
        warnings: fixture.mode === "blocked"
            ? ["策略来源 shared-share 已停用"] : [],
        policy: fixture.policyData,
        installed: fixture.installedData,
        sources: fixture.policyData.sources,
        trustedKeys: fixture.policyData.trustedKeys,
        packages: [
            { packageId: "org.example.tessdata.base", release: "1.0.0" },
            { packageId: "com.example.asset-ocr", release: "3.1.0" },
            { packageId: "com.ops.custom-ocr", release: "0.9.1" }
        ]
    })

    readonly property var readyReport: ({
        ok: true,
        ready: true,
        previewToken: "preview-token-demo",
        expiresAt: "2026-12-27T17:30:00Z",
        sourceId: "factory-usb",
        sourceLabel: "Factory USB drop",
        packageId: "com.example.asset-ocr",
        release: "3.2.0",
        manifestSha256: "4d3c2b1a0f9e8d7c6b5a4938271605f4e3d2c1b0a9f8e7d6c5b4a39281706f5e",
        signerKeyId: "release-2026",
        signerFingerprint: "8f3a4c1d9e2b7a60",
        rows: [
            {
                language: "eng",
                action: "retain",
                size: 4118320,
                sha256: "1a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d6e7f809",
                message: "未包含在新包中，将保留当前语言包"
            },
            {
                language: "chi_sim",
                action: "replace",
                size: 26112000,
                sha256: "9f8e7d6c5b4a39281706f5e4d3c2b1a09f8e7d6c5b4a39281706f5e4d3c2b1a0",
                message: "将用新包替换现有语言包",
                currentSha256: "9f8e7d6c5b4a39281706f5e4d3c2b1a09f8e7d6c5b4a39281706f5e4d3c2b1a0",
                currentPackageId: "com.example.asset-ocr",
                currentRelease: "3.1.0"
            },
            {
                language: "deu",
                action: "install",
                size: 12451840,
                sha256: "77aa66bb55cc44dd33ee22ff110099887766554433221100ffeeddccbbaa9988",
                message: "将安装新语言包"
            },
            {
                language: "zz_custom-ocr",
                action: "unchanged",
                size: 102400,
                sha256: "c0ffee11223344556677889900aabbccddeeff00112233445566778899aabbcc",
                message: "文件与已安装版本一致",
                currentSha256: "c0ffee11223344556677889900aabbccddeeff00112233445566778899aabbcc",
                currentPackageId: "com.ops.custom-ocr",
                currentRelease: "0.9.1"
            }
        ],
        blockers: [],
        warnings: []
    })

    readonly property var blockedReport: ({
        ok: false,
        ready: false,
        previewToken: "",
        expiresAt: "",
        sourceId: "factory-usb",
        sourceLabel: "Factory USB drop",
        packageId: "com.example.asset-ocr",
        release: "3.2.0",
        manifestSha256: "4d3c2b1a0f9e8d7c6b5a4938271605f4e3d2c1b0a9f8e7d6c5b4a39281706f5e",
        signerKeyId: "release-2026",
        signerFingerprint: "8f3a4c1d9e2b7a60",
        code: "package_conflict",
        error: "语言包 zz_custom-ocr 已被其他包 com.example.legacy-ocr 占用",
        rows: [
            {
                language: "zz_custom-ocr",
                action: "blocked",
                size: 102400,
                sha256: "c0ffee11223344556677889900aabbccddeeff00112233445566778899aabbcc",
                message: "与其他语言包冲突",
                currentSha256: "c0ffee11223344556677889900aabbccddeeff00112233445566778899aabbcc",
                currentPackageId: "com.example.legacy-ocr",
                currentRelease: "0.8.0"
            }
        ],
        blockers: [
            {
                code: "package_conflict",
                language: "zz_custom-ocr",
                message: "语言包 zz_custom-ocr 已被其他包 com.example.legacy-ocr 占用"
            },
            {
                code: "rollback_blocked",
                message: "禁止降级安装同一语言包：当前 3.1.0，目标 3.2.0"
            },
            {
                code: "validation_failed",
                message: "语言包未能通过 OCR 引擎初始化校验"
            }
        ],
        warnings: [
            "未包含在新包中，将保留当前语言包"
        ]
    })

    readonly property var previewReport:
        fixture.mode === "blocked" ? fixture.blockedReport : fixture.readyReport

    QtObject {
        id: fakeManager
        objectName: "fakeOcrLanguagePackManager"

        property int previewCalls: 0
        property int discardCalls: 0
        property string pendingRequestId: ""

        signal previewFinished(string requestId, var report)
        signal installFinished(string requestId, var result)
        signal stateChanged()
        signal inventoryChanged(string activeRevision)

        function state() {
            return fixture.stateData
        }

        function savePolicyPatch(patch, expectedRevision) {
            const next = String(Number(expectedRevision || "0") + 1)
            return {
                ok: true,
                code: "",
                error: "",
                policyRevision: next,
                policy: fixture.policyData
            }
        }

        function requestPreview(sourceId, packageDirectory) {
            previewCalls += 1
            pendingRequestId = "preview-req-" + previewCalls
            const requestId = pendingRequestId
            Qt.callLater(function() {
                previewFinished(requestId, fixture.previewReport)
            })
            return requestId
        }

        function requestInstall(previewToken) {
            return "install-req-1"
        }

        function discardPreview(previewToken) {
            discardCalls += 1
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.canvas
    }

    OcrLanguagePackDialog {
        id: dialog
        manager: fakeManager
        autoOpen: true
        // 阻塞场景模拟只有安装权限的现场账号：配置区不显示，滚到底即是阻塞项。
        canConfigure: fixture.mode !== "blocked"
        canInstall: true
    }

    Timer {
        id: settleTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (fixture.mode === "policy") {
                dialog.scrollBodyToBottom()
                settleTimer.start()
                return
            }
            dialog.packageDirectory = fixture.packageDirectory
            dialog.requestPreview()
        }
    }

    Timer {
        id: blockedScrollTimer
        interval: 160
        repeat: false
        onTriggered: dialog.scrollBodyToBottom()
    }

    Connections {
        target: fakeManager
        ignoreUnknownSignals: true

        function onPreviewFinished(requestId, report) {
            if (fixture.mode === "blocked")
                blockedScrollTimer.start()
        }
    }

    Component.onCompleted: {
        settleTimer.start()
    }
}
