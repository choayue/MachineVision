import QtQuick
import QtQuick.Controls
import com.lcy.language
pragma ComponentBehavior: Bound

FluentButton {
    id: root

    property bool iconOnly: false

    label: root.iconOnly ? ""
           : (Language.english ? Language.text("中文") : "EN")
    glyph: root.iconOnly || label === "" ? "文" : ""
    kind: "subtle"
    onClicked: Language.toggle()

    ToolTip.visible: hovered
    // 顺带提示快捷键，避免这个功能只有知道的人才会用
    ToolTip.text: (Language.english ? Language.text("切换到中文") : "Switch to English")
                  + " (Ctrl+Shift+L)"
    ToolTip.delay: 450
}
