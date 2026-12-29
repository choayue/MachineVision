# Optional barcode/QR decoding through ZXing-C++.
#
# The reader is Apache-2.0 licensed and built as a static library so production
# deployments do not need an extra runtime DLL/dylib beside the application.
option(MACHINEVISION_WITH_ZXING
       "Build 1D/2D barcode decoding support with ZXing-C++" ON)
option(MACHINEVISION_WITH_TESSERACT
       "Build OCR support with an installed Tesseract library" ON)

if(MACHINEVISION_WITH_ZXING)
    include(FetchContent)

    set(ZXING_READERS ON CACHE BOOL "" FORCE)
    set(ZXING_WRITERS OFF CACHE STRING "" FORCE)
    set(ZXING_USE_BUNDLED_ZINT OFF CACHE BOOL "" FORCE)
    set(ZXING_C_API OFF CACHE BOOL "" FORCE)
    set(ZXING_EXAMPLES OFF CACHE BOOL "" FORCE)
    set(ZXING_UNIT_TESTS OFF CACHE BOOL "" FORCE)
    set(ZXING_BLACKBOX_TESTS OFF CACHE BOOL "" FORCE)
    set(ZXING_PYTHON_MODULE OFF CACHE BOOL "" FORCE)
    set(ZXING_DEPENDENCIES LOCAL CACHE STRING "" FORCE)

    FetchContent_Declare(zxing_cpp
        URL https://codeload.github.com/zxing-cpp/zxing-cpp/tar.gz/refs/tags/v2.3.0
        DOWNLOAD_EXTRACT_TIMESTAMP TRUE)

    # zxing-cpp still honors deprecated global BUILD_* options. open62541 and
    # other dependencies may leave BUILD_EXAMPLES enabled in the shared cache,
    # so pin the compatibility switch while this dependency configures.
    set(_machinevision_build_examples_cached FALSE)
    if(DEFINED CACHE{BUILD_EXAMPLES})
        set(_machinevision_build_examples_cached TRUE)
        set(_machinevision_build_examples "$CACHE{BUILD_EXAMPLES}")
        unset(BUILD_EXAMPLES CACHE)
    endif()
    unset(BUILD_EXAMPLES)

    set(_machinevision_build_shared_libs_defined FALSE)
    if(DEFINED BUILD_SHARED_LIBS)
        set(_machinevision_build_shared_libs_defined TRUE)
        set(_machinevision_build_shared_libs ${BUILD_SHARED_LIBS})
    endif()
    set(BUILD_SHARED_LIBS OFF)
    FetchContent_MakeAvailable(zxing_cpp)
    if(_machinevision_build_shared_libs_defined)
        set(BUILD_SHARED_LIBS ${_machinevision_build_shared_libs})
    else()
        unset(BUILD_SHARED_LIBS)
    endif()
    if(_machinevision_build_examples_cached)
        set(BUILD_EXAMPLES "${_machinevision_build_examples}" CACHE BOOL
            "Build example applications" FORCE)
    endif()
endif()

if(MACHINEVISION_WITH_TESSERACT)
    find_package(PkgConfig QUIET)
    if(PkgConfig_FOUND)
        pkg_check_modules(TESSERACT IMPORTED_TARGET tesseract)
    endif()
    if(NOT TARGET PkgConfig::TESSERACT)
        message(WARNING "Tesseract not found; OCR support will be disabled")
        set(MACHINEVISION_WITH_TESSERACT OFF)
    endif()
endif()

option(MACHINEVISION_WITH_OPENSSL
       "Build Ed25519 verification for signed OCR language packs with OpenSSL" ON)
if(MACHINEVISION_WITH_OPENSSL)
    find_package(OpenSSL QUIET COMPONENTS Crypto)
    if(NOT TARGET OpenSSL::Crypto)
        message(WARNING "OpenSSL Crypto not found; signed OCR language packs will be unavailable")
        set(MACHINEVISION_WITH_OPENSSL OFF)
    endif()
endif()
