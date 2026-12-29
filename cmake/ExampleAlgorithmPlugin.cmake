add_library(exampleAlgorithmPlugin MODULE
    plugins/example_algorithm/ExampleAlgorithmPlugin.cpp
    plugins/example_algorithm/ExampleAlgorithmPlugin.h
    plugins/example_algorithm/ExampleThresholdAlgorithm.cpp
    plugins/example_algorithm/ExampleThresholdAlgorithm.h
)

set_target_properties(exampleAlgorithmPlugin PROPERTIES
    AUTOMOC ON
    PREFIX ""
    OUTPUT_NAME "exampleAlgorithmPlugin"
)

target_include_directories(exampleAlgorithmPlugin PRIVATE
    ${PROJECT_SOURCE_DIR}/src
    ${PROJECT_SOURCE_DIR}/plugins/example_algorithm
)

target_link_libraries(exampleAlgorithmPlugin
    PRIVATE Qt6::Core Qt6::Gui machineVisionPluginApi
)
