# Tuna: a single-window macOS CEF app for https://tuna.tungo.org.
#
# Configure with the path to an extracted CEF binary distribution:
#   cmake -S . -B build -DCEF_ROOT=/path/to/cef_binary_..._macosarm64_minimal \
#         -DPROJECT_ARCH=arm64 -DCMAKE_BUILD_TYPE=Release
#   cmake --build build -j
#
# The app bundle is written to build/Release/Tuna.app.
# This follows the layout of CEF's tests/cefsimple/CMakeLists.txt.

cmake_minimum_required(VERSION 3.21)

set(CMAKE_CONFIGURATION_TYPES Debug Release CACHE STRING
    "Supported configurations" FORCE)

project(tuna_cef)

if(NOT "${CMAKE_SYSTEM_NAME}" STREQUAL "Darwin")
  message(FATAL_ERROR "Tuna is a macOS-only app.")
endif()

set(TUNA_VERSION "0.0.0" CACHE STRING "Version written to the app's Info.plist")

set(CMAKE_MODULE_PATH ${CMAKE_MODULE_PATH} "${CEF_ROOT}/cmake")
find_package(CEF REQUIRED)

add_subdirectory(${CEF_LIBCEF_DLL_WRAPPER_PATH} libcef_dll_wrapper)

list(APPEND CEF_COMPILER_FLAGS -fobjc-arc)

set(TUNA_SRCS
  src/main_mac.mm
  src/tuna_client.h
  src/tuna_client.mm
  )
set(TUNA_HELPER_SRCS
  src/process_helper_mac.cc
  )

set(CEF_TARGET "Tuna")
set(CEF_HELPER_TARGET "Tuna_Helper")
set(CEF_HELPER_OUTPUT_NAME "Tuna Helper")

SET_CEF_TARGET_OUT_DIR()

set(CEF_APP "${CEF_TARGET_OUT_DIR}/${CEF_TARGET}.app")

# Variables referenced from mac/Info.plist.in.
set(EXECUTABLE_NAME "${CEF_TARGET}")
set(PRODUCT_NAME "${CEF_TARGET}")
set(VERSION_SHORT "${TUNA_VERSION}")

add_executable(${CEF_TARGET} MACOSX_BUNDLE ${TUNA_SRCS})
SET_EXECUTABLE_TARGET_PROPERTIES(${CEF_TARGET})
add_dependencies(${CEF_TARGET} libcef_dll_wrapper)
target_include_directories(${CEF_TARGET} PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src")
target_link_libraries(${CEF_TARGET} libcef_dll_wrapper ${CEF_STANDARD_LIBS})
set_target_properties(${CEF_TARGET} PROPERTIES
  MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/mac/Info.plist.in"
  )

COPY_MAC_FRAMEWORK("${CEF_TARGET}" "${CEF_BINARY_DIR}" "${CEF_APP}")

# CEF's licence and the Chromium credits must ship with the binary.
add_custom_command(
  TARGET ${CEF_TARGET}
  POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E make_directory "${CEF_APP}/Contents/Resources"
  COMMAND ${CMAKE_COMMAND} -E copy "${CEF_ROOT}/LICENSE.txt"
          "${CEF_APP}/Contents/Resources/CEF-LICENSE.txt"
  COMMAND ${CMAKE_COMMAND} -E copy "${CEF_ROOT}/CREDITS.html"
          "${CEF_APP}/Contents/Resources/CREDITS.html"
  VERBATIM
  )

# One helper app bundle per CEF process type (renderer, GPU, ...).
foreach(_suffix_list ${CEF_HELPER_APP_SUFFIXES})
  string(REPLACE ":" ";" _suffix_list ${_suffix_list})
  list(GET _suffix_list 0 _name_suffix)
  list(GET _suffix_list 1 _target_suffix)
  list(GET _suffix_list 2 _plist_suffix)

  set(_helper_target "${CEF_HELPER_TARGET}${_target_suffix}")
  set(_helper_output_name "${CEF_HELPER_OUTPUT_NAME}${_name_suffix}")

  set(_helper_info_plist "${CMAKE_CURRENT_BINARY_DIR}/helper-Info${_target_suffix}.plist")
  file(READ "${CMAKE_CURRENT_SOURCE_DIR}/mac/helper-Info.plist.in" _plist_contents)
  string(REPLACE "\${EXECUTABLE_NAME}" "${_helper_output_name}" _plist_contents ${_plist_contents})
  string(REPLACE "\${PRODUCT_NAME}" "${_helper_output_name}" _plist_contents ${_plist_contents})
  string(REPLACE "\${BUNDLE_ID_SUFFIX}" "${_plist_suffix}" _plist_contents ${_plist_contents})
  string(REPLACE "\${VERSION_SHORT}" "${TUNA_VERSION}" _plist_contents ${_plist_contents})
  file(WRITE ${_helper_info_plist} ${_plist_contents})

  add_executable(${_helper_target} MACOSX_BUNDLE ${TUNA_HELPER_SRCS})
  SET_EXECUTABLE_TARGET_PROPERTIES(${_helper_target})
  add_dependencies(${_helper_target} libcef_dll_wrapper)
  target_link_libraries(${_helper_target} libcef_dll_wrapper ${CEF_STANDARD_LIBS})
  set_target_properties(${_helper_target} PROPERTIES
    MACOSX_BUNDLE_INFO_PLIST ${_helper_info_plist}
    OUTPUT_NAME ${_helper_output_name}
    )

  add_dependencies(${CEF_TARGET} "${_helper_target}")

  add_custom_command(
    TARGET ${CEF_TARGET}
    POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_directory
            "${CEF_TARGET_OUT_DIR}/${_helper_output_name}.app"
            "${CEF_APP}/Contents/Frameworks/${_helper_output_name}.app"
    VERBATIM
    )
endforeach()

PRINT_CEF_CONFIG()
