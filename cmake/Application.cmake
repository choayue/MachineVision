set_source_files_properties(ui/qml/Theme.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)
set_source_files_properties(ui/qml/Language.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)

qt_add_qml_module(AppTheme
    URI com.lcy.theme
    OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/com/lcy/theme
    QML_FILES
        ui/qml/Theme.qml
)

target_link_libraries(AppTheme PRIVATE Qt6::Qml AppCore)

qt_add_qml_module(AppLanguage
    URI com.lcy.language
    OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/com/lcy/language
    QML_FILES
        ui/qml/Language.qml
)

target_link_libraries(AppLanguage PRIVATE Qt6::Qml AppCore)

qt_add_executable(appMachineVision
    src/app/main.cpp
)

qt_add_qml_module(appMachineVision
    URI MachineVision
    QML_FILES
        ui/qml/Main.qml
        ui/qml/MainContent.qml
        ui/qml/logic/StateMachineDocuments.js
        ui/qml/logic/Focus.js
        ui/qml/logic/IconCatalog.js
        ui/qml/logic/ScriptParameterAssist.js
        ui/qml/logic/ExportUtils.js
        ui/qml/logic/ExportPresetStore.js
        ui/qml/logic/QueryPresetStore.js
        ui/qml/logic/RecordTemplateExchange.js
        ui/qml/logic/StructuredValue.js
        ui/qml/logic/ApplicationConfig.js
        ui/qml/logic/ProductionRecordFields.js
        ui/qml/logic/DefaultWorkspace.js
        ui/qml/logic/CameraParameters.js
        ui/qml/logic/ConnectionTypeSchema.js
        ui/qml/logic/StateGraphRouting.js
        ui/qml/components/NavigationSidebar.qml
        ui/qml/components/NavigationItem.qml
        ui/qml/components/AppLoadingOverlay.qml
        ui/qml/components/BottomBar.qml
        ui/qml/components/FluentButton.qml
        ui/qml/components/FluentActionButton.qml
        ui/qml/components/FluentCard.qml
        ui/qml/components/TechnicalGrid.qml
        ui/qml/components/FluentIconBadge.qml
        ui/qml/components/FluentPageHeader.qml
        ui/qml/components/FluentPopupTransition.qml
        ui/qml/components/FluentEmptyState.qml
        ui/qml/components/FluentElevation.qml
        ui/qml/components/FluentScrollBar.qml
        ui/qml/components/FluentSectionTitle.qml
        ui/qml/components/FluentPanelHeader.qml
        ui/qml/components/FluentTag.qml
        ui/qml/components/FluentListItem.qml
        ui/qml/components/FluentDetailSection.qml
        ui/qml/components/FluentFormFooter.qml
        ui/qml/components/FluentStatStrip.qml
        ui/qml/components/FluentFieldLabel.qml
        ui/qml/components/FluentIcon.qml
        ui/qml/components/FluentTextField.qml
        ui/qml/components/FluentTextArea.qml
        ui/qml/components/JsonValueEditorDialog.qml
        ui/qml/components/FluentComboBox.qml
        ui/qml/components/FluentCheckBox.qml
        ui/qml/components/FluentSwitch.qml
        ui/qml/components/FluentSpinBox.qml
        ui/qml/components/FluentSlider.qml
        ui/qml/components/FluentRadioButton.qml
        ui/qml/components/FluentProgressRing.qml
        ui/qml/components/FluentStateMark.qml
        ui/qml/components/FluentStatusPill.qml
        ui/qml/components/FluentInfoBar.qml
        ui/qml/components/CameraParameterFormWidget.qml
        ui/qml/components/FluentTabButton.qml
        ui/qml/components/FluentMenuItem.qml
        ui/qml/components/SettingsDialog.qml
        ui/qml/components/LanguageToggle.qml
        ui/qml/components/ImageWindow.qml
        ui/qml/components/CaptureJobPanel.qml
        ui/qml/components/ResultTrendChart.qml
        ui/qml/components/RunDashboardWidget.qml
        ui/qml/components/ArrayScanResultWidget.qml
        ui/qml/components/IoMappingDialog.qml
        ui/qml/components/IoOutputMappingDialog.qml
        ui/qml/components/StateNode.qml
        ui/qml/components/ProductionActionPanel.qml
        ui/qml/components/ArrayScanEditor.qml
        ui/qml/components/ArrayScanDialog.qml
        ui/qml/pages/LoginPage.qml
        ui/qml/pages/UsersPage.qml
        ui/qml/pages/DiagnosticsPage.qml
        ui/qml/pages/RunPage.qml
        ui/qml/pages/GlobalVariablesPage.qml
        ui/qml/pages/RecipePage.qml
        ui/qml/pages/DatabasePage.qml
        ui/qml/pages/ConnectionPage.qml
        ui/qml/pages/CameraPage.qml
        ui/qml/pages/CalibrationPage.qml
        ui/qml/pages/DataQueryPage.qml
        ui/qml/pages/IoDebugPage.qml
        ui/qml/pages/ImageBrowserPage.qml
        ui/qml/pages/PluginManagementPage.qml
        ui/qml/pages/MotionPage.qml
        ui/qml/pages/ScriptPage.qml
        ui/qml/pages/StateMachinePage.qml
        ui/qml/panels/ConnectionSettingsPanel.qml
        ui/qml/panels/StateInspectorPanel.qml
        ui/qml/panels/StateGraphCanvas.qml
        ui/qml/panels/MotionAxisEditor.qml
        ui/qml/panels/MotionCameraPreview.qml
        ui/qml/panels/MotionPointPanel.qml
        ui/qml/dialogs/AlgorithmDialog.qml
        ui/qml/dialogs/AcceptanceChecklistDialog.qml
        ui/qml/dialogs/BatchImageDialog.qml
        ui/qml/dialogs/OfflineSessionDialog.qml
        ui/qml/dialogs/ScriptHelpDialog.qml
        ui/qml/dialogs/ScriptSnippetEditorDialog.qml
        ui/qml/dialogs/ScriptSnippetLibraryDialog.qml
        ui/qml/dialogs/ScriptSnippetListPanel.qml
        ui/qml/dialogs/ScriptSnippetDetailPanel.qml
        ui/qml/dialogs/ScriptActionDialog.qml
        ui/qml/dialogs/ScriptParameterDialog.qml
        ui/qml/dialogs/ControlActionsDialog.qml
        ui/qml/dialogs/StationOperationsDialog.qml
        ui/qml/dialogs/QualitySpecDialog.qml
        ui/qml/dialogs/OutputTargetDialog.qml
        ui/qml/dialogs/RoleManagementDialog.qml
        ui/qml/dialogs/DeploymentRequirementsDialog.qml
        ui/qml/dialogs/DeploymentBindingProfileDialog.qml
        ui/qml/dialogs/CameraMigrationDialog.qml
        ui/qml/dialogs/ProductionFieldsDialog.qml
        ui/qml/dialogs/ProductionTemplateDialog.qml
        ui/qml/dialogs/OcrLanguagePackDialog.qml
)

set_target_properties(appMachineVision PROPERTIES
    MACOSX_BUNDLE_BUNDLE_VERSION ${PROJECT_VERSION}
    MACOSX_BUNDLE_SHORT_VERSION_STRING ${PROJECT_VERSION_MAJOR}.${PROJECT_VERSION_MINOR}
    MACOSX_BUNDLE TRUE
    WIN32_EXECUTABLE TRUE
)

target_link_libraries(appMachineVision
    PRIVATE Qt6::Quick Qt6::QuickControls2 Qt6::QuickDialogs2 systemMonitor ConnectionManager CameraManager ExecutionManager
            ApplicationRecipeManager ProductionStore MotionManager AlgorithmManager AuthManager AppCore AppTheme AppLanguage
            CalibrationManager
)

target_include_directories(appMachineVision PRIVATE ${PROJECT_SOURCE_DIR}/src)

add_dependencies(appMachineVision hikCameraPlugin)
add_dependencies(appMachineVision exampleAlgorithmPlugin)
if(TARGET aravisCameraPlugin)
    add_dependencies(appMachineVision aravisCameraPlugin)
endif()
