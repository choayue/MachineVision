import QtQuick
import com.lcy.theme
import "."

// uiShot 夹具：profileDialog
Item {
    width: 1280
    height: 820

    DeploymentBindingProfileFixture {
        anchors.fill: parent
        mode: "profileDialog"
    }
}
