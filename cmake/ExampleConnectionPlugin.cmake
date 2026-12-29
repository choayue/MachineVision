add_library(exampleConnectionPlugin MODULE
    plugins/example_connection/ExampleConnection.cpp
    plugins/example_connection/ExampleConnection.h
    plugins/example_connection/ExampleConnectionPlugin.cpp
    plugins/example_connection/ExampleConnectionPlugin.h
)

set_target_properties(exampleConnectionPlugin PROPERTIES
    AUTOMOC ON
    PREFIX ""
    OUTPUT_NAME "exampleConnectionPlugin"
)

target_include_directories(exampleConnectionPlugin PRIVATE
    ${PROJECT_SOURCE_DIR}/src
    ${PROJECT_SOURCE_DIR}/plugins/example_connection
)

target_link_libraries(exampleConnectionPlugin
    PRIVATE Qt6::Core Qt6::Gui machineVisionPluginApi
)

add_custom_command(TARGET exampleConnectionPlugin POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
        "${PROJECT_SOURCE_DIR}/plugins/example_connection/example_connection.plugin.json"
        "$<TARGET_FILE_DIR:exampleConnectionPlugin>/example_connection.plugin.json"
)
