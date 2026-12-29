add_library(machineVisionPluginApi INTERFACE)
target_include_directories(machineVisionPluginApi INTERFACE
    ${PROJECT_SOURCE_DIR}/src
)

qt_add_qml_module(AppCore
    URI com.lcy.core
    OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/com/lcy/core
    SOURCES
        src/configuration/FileConfig.h
        src/configuration/FileConfig.cpp
        src/logging/Logger.h
        src/logging/Logger.cpp
        src/variables/GlobalVariableManager.h
        src/variables/GlobalVariableManager.cpp
)

target_include_directories(AppCore PRIVATE
    ${PROJECT_SOURCE_DIR}/src
    ${PROJECT_SOURCE_DIR}/src/configuration
    ${PROJECT_SOURCE_DIR}/src/logging
    ${PROJECT_SOURCE_DIR}/src/variables
)

target_link_libraries(AppCore
    PRIVATE Qt6::Core Qt6::Gui Qt6::Qml
)

qt_add_qml_module(AuthManager
    URI com.lcy.authManager
    OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/com/lcy/authManager
    SOURCES
        src/auth/AuthManager.cpp
        src/auth/AuthManager.h
)

target_include_directories(AuthManager PRIVATE
    ${PROJECT_SOURCE_DIR}/src
    ${PROJECT_SOURCE_DIR}/src/auth
)

target_link_libraries(AuthManager
    PRIVATE Qt6::Core Qt6::Qml Qt6::Network
)

add_library(OcrLanguagePackCore STATIC
    src/diagnostics/OcrLanguagePackStore.cpp
    src/diagnostics/OcrLanguagePackStore.h
    src/diagnostics/TessdataResolver.cpp
    src/diagnostics/TessdataResolver.h
)

target_include_directories(OcrLanguagePackCore PUBLIC
    ${PROJECT_SOURCE_DIR}/src
)

target_link_libraries(OcrLanguagePackCore
    PUBLIC Qt6::Core
)
if(MACHINEVISION_WITH_OPENSSL AND TARGET OpenSSL::Crypto)
    target_link_libraries(OcrLanguagePackCore PUBLIC OpenSSL::Crypto)
    target_compile_definitions(OcrLanguagePackCore PUBLIC MACHINEVISION_WITH_OPENSSL=1)
endif()
if(MACHINEVISION_WITH_TESSERACT AND TARGET PkgConfig::TESSERACT)
    target_link_libraries(OcrLanguagePackCore PUBLIC PkgConfig::TESSERACT)
    target_compile_definitions(OcrLanguagePackCore PUBLIC MACHINEVISION_WITH_TESSERACT=1)
endif()

qt_add_qml_module(systemMonitor
    URI com.lcy.systemMonitor
    OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/com/lcy/systemMonitor
    SOURCES
        src/diagnostics/AcceptanceChecklist.cpp
        src/diagnostics/AcceptanceChecklist.h
        src/diagnostics/DiagnosticsBundle.cpp
        src/diagnostics/DiagnosticsBundle.h
        src/diagnostics/OcrLanguagePackManager.cpp
        src/diagnostics/OcrLanguagePackManager.h
        src/system/SystemMonitor.cpp
        src/system/SystemMonitor.h
)

target_link_libraries(systemMonitor
    PRIVATE Qt6::Core Qt6::Qml Qt6::Concurrent AuthManager OcrLanguagePackCore
)

target_include_directories(systemMonitor PRIVATE
    ${PROJECT_SOURCE_DIR}/src
    ${PROJECT_SOURCE_DIR}/src/system
    ${PROJECT_SOURCE_DIR}/src/diagnostics
)

add_library(ConnectionTypeSchema STATIC
    src/connections/ConnectionTypeSchema.cpp
    src/connections/ConnectionTypeSchema.h
)

target_include_directories(ConnectionTypeSchema PUBLIC
    ${PROJECT_SOURCE_DIR}/src
)

target_link_libraries(ConnectionTypeSchema
    PUBLIC Qt6::Core
)

set(CONNECTION_MANAGER_SOURCES
    src/connections/AbstractConnection.cpp
    src/connections/AbstractConnection.h
    src/connections/ModbusClientBase.cpp
    src/connections/ModbusClientBase.h
    src/connections/ModbusTcpClient.cpp
    src/connections/ModbusTcpClient.h
    src/connections/ModbusRtuClient.cpp
    src/connections/ModbusRtuClient.h
    src/connections/SerialConnection.cpp
    src/connections/SerialConnection.h
    src/connections/ConnectionManager.cpp
    src/connections/ConnectionManager.h
    src/connections/TcpConnection.cpp
    src/connections/TcpConnection.h
    src/connections/UdpConnection.cpp
    src/connections/UdpConnection.h
    src/connections/WebSocketConnection.cpp
    src/connections/WebSocketConnection.h
    src/connections/HttpConnection.cpp
    src/connections/HttpConnection.h
    src/connections/MqttConnection.cpp
    src/connections/MqttConnection.h
)
if(MACHINEVISION_WITH_INDUSTRIAL_PROTOCOLS)
    list(APPEND CONNECTION_MANAGER_SOURCES
        src/connections/OpcUaConnection.cpp
        src/connections/OpcUaConnection.h
        src/connections/EtherNetIpConnection.cpp
        src/connections/EtherNetIpConnection.h
    )
endif()

qt_add_qml_module(ConnectionManager
    URI com.lcy.connectionManager
    OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/com/lcy/connectionManager
    SOURCES ${CONNECTION_MANAGER_SOURCES}
)

target_include_directories(ConnectionManager PRIVATE
    ${MACHINEVISION_PLCTAG_INCLUDE_DIR}
    ${PROJECT_SOURCE_DIR}/src
    ${PROJECT_SOURCE_DIR}/src/connections
)

target_link_libraries(ConnectionManager
    PRIVATE Qt6::SerialBus Qt6::SerialPort Qt6::Gui Qt6::Network Qt6::WebSockets AuthManager
            ConnectionTypeSchema
)
if(MACHINEVISION_WITH_INDUSTRIAL_PROTOCOLS)
    target_link_libraries(ConnectionManager PRIVATE open62541 plctag_static)
    target_compile_definitions(ConnectionManager PRIVATE MACHINEVISION_WITH_INDUSTRIAL_PROTOCOLS=1)
endif()

qt_add_qml_module(CameraManager
    URI com.lcy.cameraManager
    OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/com/lcy/cameraManager
    SOURCES
        src/cameras/AcquisitionDiagnostics.cpp
        src/cameras/AcquisitionDiagnostics.h
        src/cameras/SimulatedCamera.cpp
        src/cameras/SimulatedCamera.h
        src/cameras/CameraWorker.cpp
        src/cameras/CameraWorker.h
        src/cameras/CameraPreviewImageProvider.cpp
        src/cameras/CameraPreviewImageProvider.h
        src/cameras/CameraParameterSchema.cpp
        src/cameras/CameraParameterSchema.h
        src/cameras/CameraManager.cpp
        src/cameras/CameraManager.h
        src/cameras/CameraRecipeManager.cpp
        src/cameras/CameraRecipeManager.h
        src/cameras/PluginManager.cpp
        src/cameras/PluginManager.h
)

target_include_directories(CameraManager PRIVATE
    ${PROJECT_SOURCE_DIR}/src
    ${PROJECT_SOURCE_DIR}/src/cameras
)

target_link_libraries(CameraManager
    PRIVATE Qt6::Gui Qt6::Quick Qt6::Concurrent
            machineVisionPluginApi AuthManager ConnectionTypeSchema
)

qt_add_qml_module(ExecutionManager
    URI com.lcy.executionManager
    OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/com/lcy/executionManager
    SOURCES
        src/execution/CaptureJobCoordinator.cpp
        src/execution/CaptureJobCoordinator.h
        src/execution/CaptureViewExecutionService.cpp
        src/execution/CaptureViewExecutionService.h
        src/execution/StationHandshake.cpp
        src/execution/StationHandshake.h
        src/execution/StationReadiness.cpp
        src/execution/StationReadiness.h
        src/execution/ExecutionController.cpp
        src/execution/ExecutionController.h
        src/execution/IoSignalRouter.cpp
        src/execution/IoSignalRouter.h
        src/execution/InspectionResultStore.cpp
        src/execution/InspectionResultStore.h
        src/execution/StateMachineActionWorker.cpp
        src/execution/StateMachineActionWorker.h
        src/execution/StateMachineRunner.cpp
        src/execution/StateMachineRunner.h
)

target_include_directories(ExecutionManager PRIVATE
    ${PROJECT_SOURCE_DIR}/src
    ${PROJECT_SOURCE_DIR}/src/execution
)

target_link_libraries(ExecutionManager
    PRIVATE Qt6::Core Qt6::Qml AuthManager CameraManager
)

qt_add_qml_module(ApplicationRecipeManager
    URI com.lcy.recipeManager
    OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/com/lcy/recipeManager
    SOURCES
        src/diagnostics/RuntimeRequirements.cpp
        src/diagnostics/RuntimeRequirements.h
        src/offline/OfflineSessionStore.cpp
        src/offline/OfflineSessionStore.h
        src/offline/StationInventoryStore.cpp
        src/offline/StationInventoryStore.h
        src/recipes/ApplicationRecipeManager.cpp
        src/recipes/ApplicationRecipeManager.h
        src/recipes/SiteBindingProfileStore.cpp
        src/recipes/SiteBindingProfileStore.h
)

target_include_directories(ApplicationRecipeManager PRIVATE
    ${PROJECT_SOURCE_DIR}/src
    ${PROJECT_SOURCE_DIR}/src/offline
    ${PROJECT_SOURCE_DIR}/src/recipes
)

target_link_libraries(ApplicationRecipeManager
    PRIVATE Qt6::Core Qt6::Qml AuthManager ConnectionTypeSchema
)

qt_add_qml_module(ProductionStore
    URI com.lcy.productionStore
    OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/com/lcy/productionStore
    SOURCES
        src/persistence/ProductionJournal.h
        src/persistence/PostgresStore.cpp
        src/persistence/PostgresStore.h
        src/persistence/PostgresWorker.cpp
        src/persistence/PostgresWorker.h
)

target_include_directories(ProductionStore PRIVATE
    ${PROJECT_SOURCE_DIR}/src
    ${PROJECT_SOURCE_DIR}/src/persistence
)

target_link_libraries(ProductionStore
    PRIVATE Qt6::Core Qt6::Qml Qt6::Sql AuthManager
)

qt_add_qml_module(MotionManager
    URI com.lcy.motionManager
    OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/com/lcy/motionManager
    SOURCES
        src/motion/MotionManager.cpp
        src/motion/MotionManager.h
)

target_include_directories(MotionManager PRIVATE
    ${PROJECT_SOURCE_DIR}/src
    ${PROJECT_SOURCE_DIR}/src/motion
)

target_link_libraries(MotionManager
    PRIVATE Qt6::Core Qt6::Qml Qt6::SerialBus
)

qt_add_qml_module(CalibrationManager
    URI com.lcy.calibrationManager
    OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/com/lcy/calibrationManager
    SOURCES
        src/calibration/CalibrationManager.cpp
        src/calibration/CalibrationManager.h
)

target_include_directories(CalibrationManager PRIVATE
    ${PROJECT_SOURCE_DIR}/src
    ${PROJECT_SOURCE_DIR}/src/calibration
)

target_link_libraries(CalibrationManager
    PRIVATE Qt6::Core Qt6::Gui Qt6::Qml Qt6::Concurrent
)

qt_add_qml_module(AlgorithmManager
    URI com.lcy.algorithmManager
    OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/com/lcy/algorithmManager
    SOURCES
        src/algorithms/AbstractAlgorithm.cpp
        src/algorithms/AbstractAlgorithm.h
        src/algorithms/VisionTools.cpp
        src/algorithms/VisionTools.h
        src/algorithms/LineFindAlgorithm.cpp
        src/algorithms/LineFindAlgorithm.h
        src/algorithms/CircleFindAlgorithm.cpp
        src/algorithms/CircleFindAlgorithm.h
        src/algorithms/AlgorithmManager.cpp
        src/algorithms/AlgorithmManager.h
        src/algorithms/script/AlgorithmScriptEngine.cpp
        src/algorithms/script/AlgorithmScriptEngine.h
        src/algorithms/script/ScriptApi.h
        src/algorithms/script/ScriptApi.cpp
        src/algorithms/script/ScriptEngineView.cpp
        src/algorithms/script/ScriptManager.h
        src/algorithms/script/ScriptManager.cpp
        src/algorithms/script/ScriptReference.h
        src/algorithms/script/ScriptReference.cpp
        src/algorithms/script/ScriptHighlighter.h
        src/algorithms/script/ScriptHighlighter.cpp
        src/algorithms/script/ScriptDebugInstrumenter.h
        src/algorithms/script/ScriptDebugInstrumenter.cpp
        src/algorithms/script/ScriptSnippetStore.h
        src/algorithms/script/ScriptSnippetStore.cpp
)

target_include_directories(AlgorithmManager PRIVATE
    ${PROJECT_SOURCE_DIR}/src
    ${PROJECT_SOURCE_DIR}/src/algorithms
    ${PROJECT_SOURCE_DIR}/src/algorithms/script
    ${PROJECT_SOURCE_DIR}/src/execution
)

target_link_libraries(AlgorithmManager
    PRIVATE Qt6::Gui Qt6::Quick Qt6::Network ExecutionManager MotionManager AppCore
            OcrLanguagePackCore
)
if(TARGET Qt6::QmlPrivate)
    target_link_libraries(AlgorithmManager PRIVATE Qt6::QmlPrivate)
    target_compile_definitions(AlgorithmManager PRIVATE MACHINEVISION_HAVE_QML_PRIVATE_PARSER=1)
endif()
if(MACHINEVISION_WITH_ZXING AND TARGET ZXing::ZXing)
    target_link_libraries(AlgorithmManager PRIVATE ZXing::ZXing)
    target_compile_definitions(AlgorithmManager PRIVATE MACHINEVISION_WITH_ZXING=1)
endif()
if(MACHINEVISION_WITH_TESSERACT AND TARGET PkgConfig::TESSERACT)
    target_link_libraries(AlgorithmManager PRIVATE PkgConfig::TESSERACT)
    target_compile_definitions(AlgorithmManager PRIVATE MACHINEVISION_WITH_TESSERACT=1)
endif()
