include(GNUInstallDirs)

if(APPLE)
    set(MACHINEVISION_PLUGIN_OUTPUT_DIR
        "$<TARGET_BUNDLE_DIR:appMachineVision>/Contents/PlugIns/MachineVision")
else()
    set(MACHINEVISION_PLUGIN_OUTPUT_DIR
        "$<TARGET_FILE_DIR:appMachineVision>/plugins")
endif()

install(TARGETS appMachineVision
    BUNDLE DESTINATION .
    LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR}
)

if(APPLE)
    set(MACHINEVISION_PLUGIN_INSTALL_DIR
        "appMachineVision.app/Contents/PlugIns/MachineVision")
else()
    set(MACHINEVISION_PLUGIN_INSTALL_DIR
        "${CMAKE_INSTALL_BINDIR}/plugins")
endif()

function(machinevision_deploy_plugin plugin_target manifest_file)
    if(NOT TARGET ${plugin_target})
        return()
    endif()
    if(NOT EXISTS "${manifest_file}")
        message(FATAL_ERROR
            "Plugin manifest for ${plugin_target} does not exist: ${manifest_file}")
    endif()

    get_filename_component(manifest_name "${manifest_file}" NAME)
    list(APPEND MACHINEVISION_DEPLOYED_PLUGIN_MANIFESTS "${manifest_name}")
    set(MACHINEVISION_DEPLOYED_PLUGIN_MANIFESTS
        "${MACHINEVISION_DEPLOYED_PLUGIN_MANIFESTS}" PARENT_SCOPE)

    add_custom_command(TARGET appMachineVision POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E make_directory "${MACHINEVISION_PLUGIN_OUTPUT_DIR}"
        COMMAND ${CMAKE_COMMAND} -E copy_if_different
            "$<TARGET_FILE:${plugin_target}>"
            "${MACHINEVISION_PLUGIN_OUTPUT_DIR}/$<TARGET_FILE_NAME:${plugin_target}>"
        COMMAND ${CMAKE_COMMAND} -E copy_if_different
            "${manifest_file}"
            "${MACHINEVISION_PLUGIN_OUTPUT_DIR}/${manifest_name}"
        COMMENT "Deploying ${plugin_target}"
    )

    if(NOT APPLE)
        install(TARGETS ${plugin_target}
            LIBRARY DESTINATION ${MACHINEVISION_PLUGIN_INSTALL_DIR}
            RUNTIME DESTINATION ${MACHINEVISION_PLUGIN_INSTALL_DIR}
        )
        install(FILES ${manifest_file}
            DESTINATION ${MACHINEVISION_PLUGIN_INSTALL_DIR}
        )
    endif()
endfunction()

set(MACHINEVISION_DEPLOYED_PLUGIN_MANIFESTS "")
machinevision_deploy_plugin(
    hikCameraPlugin
    "${PROJECT_SOURCE_DIR}/plugins/hik_camera/hik_camera.plugin.json"
)
machinevision_deploy_plugin(
    aravisCameraPlugin
    "${PROJECT_SOURCE_DIR}/plugins/aravis_camera/aravis_camera.plugin.json"
)
machinevision_deploy_plugin(
    exampleAlgorithmPlugin
    "${PROJECT_SOURCE_DIR}/plugins/example_algorithm/example_algorithm.plugin.json"
)

set(MACHINEVISION_PLUGIN_MANIFEST_JSON "")
list(LENGTH MACHINEVISION_DEPLOYED_PLUGIN_MANIFESTS
    MACHINEVISION_DEPLOYED_PLUGIN_COUNT)
set(MACHINEVISION_DEPLOYED_PLUGIN_INDEX 0)
foreach(plugin_manifest IN LISTS MACHINEVISION_DEPLOYED_PLUGIN_MANIFESTS)
    math(EXPR MACHINEVISION_DEPLOYED_PLUGIN_INDEX
        "${MACHINEVISION_DEPLOYED_PLUGIN_INDEX} + 1")
    if(NOT MACHINEVISION_DEPLOYED_PLUGIN_INDEX EQUAL
            MACHINEVISION_DEPLOYED_PLUGIN_COUNT)
        set(MACHINEVISION_PLUGIN_MANIFEST_SEPARATOR ",")
    else()
        set(MACHINEVISION_PLUGIN_MANIFEST_SEPARATOR "")
    endif()
    string(APPEND MACHINEVISION_PLUGIN_MANIFEST_JSON
        "    \"${plugin_manifest}\"${MACHINEVISION_PLUGIN_MANIFEST_SEPARATOR}\n")
endforeach()

set(MACHINEVISION_RUNTIME_MANIFEST
    "${CMAKE_CURRENT_BINARY_DIR}/runtime-manifest.json")
file(GENERATE
    OUTPUT "${MACHINEVISION_RUNTIME_MANIFEST}"
    CONTENT
"{
  \"schemaVersion\": 1,
  \"application\": \"MachineVision\",
  \"appVersion\": \"${PROJECT_VERSION}\",
  \"qtVersion\": \"${Qt6Core_VERSION}\",
  \"buildType\": \"${CMAKE_BUILD_TYPE}\",
  \"plugins\": [
${MACHINEVISION_PLUGIN_MANIFEST_JSON}  ]
}
"
)

if(APPLE)
    set(MACHINEVISION_RUNTIME_MANIFEST_INSTALL_DIR
        "appMachineVision.app/Contents/Resources")
    add_custom_command(TARGET appMachineVision POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E make_directory
            "$<TARGET_BUNDLE_DIR:appMachineVision>/Contents/Resources"
        COMMAND ${CMAKE_COMMAND} -E copy_if_different
            "${MACHINEVISION_RUNTIME_MANIFEST}"
            "$<TARGET_BUNDLE_DIR:appMachineVision>/Contents/Resources/runtime-manifest.json"
        COMMENT "Staging runtime deployment manifest"
    )
else()
    set(MACHINEVISION_RUNTIME_MANIFEST_INSTALL_DIR
        "${CMAKE_INSTALL_DATADIR}/machinevision")
    add_custom_command(TARGET appMachineVision POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_if_different
            "${MACHINEVISION_RUNTIME_MANIFEST}"
            "$<TARGET_FILE_DIR:appMachineVision>/runtime-manifest.json"
        COMMENT "Staging runtime deployment manifest"
    )
endif()

install(FILES "${MACHINEVISION_RUNTIME_MANIFEST}"
    DESTINATION "${MACHINEVISION_RUNTIME_MANIFEST_INSTALL_DIR}"
)
