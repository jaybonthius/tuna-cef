cmake_minimum_required(VERSION 3.21)
project(tuna)

list(APPEND CMAKE_MODULE_PATH "${CEF_ROOT}/cmake")
find_package(CEF REQUIRED)
add_subdirectory(${CEF_LIBCEF_DLL_WRAPPER_PATH} libcef_dll_wrapper)
list(APPEND CEF_COMPILER_FLAGS -fobjc-arc)
SET_CEF_TARGET_OUT_DIR()
set(APP "${CEF_TARGET_OUT_DIR}/Tuna.app")

function(tuna_bundle target name id_suffix ui_element)
  set(NAME "${name}")
  set(ID_SUFFIX "${id_suffix}")
  set(UI_ELEMENT "${ui_element}")
  configure_file(mac/Info.plist.in "${target}.plist")
  SET_EXECUTABLE_TARGET_PROPERTIES(${target})
  target_link_libraries(${target} libcef_dll_wrapper ${CEF_STANDARD_LIBS})
  set_target_properties(${target} PROPERTIES OUTPUT_NAME "${name}"
    MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_BINARY_DIR}/${target}.plist")
endfunction()

add_executable(Tuna MACOSX_BUNDLE src/main.mm)
tuna_bundle(Tuna "Tuna" "" false)
COPY_MAC_FRAMEWORK(Tuna "${CEF_BINARY_DIR}" "${APP}")

# One helper app per CEF process type.
foreach(suffix ${CEF_HELPER_APP_SUFFIXES})
  string(REPLACE ":" ";" suffix ${suffix})
  list(GET suffix 0 name_suffix)
  list(GET suffix 1 target_suffix)
  list(GET suffix 2 plist_suffix)
  set(helper "Tuna_Helper${target_suffix}")
  add_executable(${helper} MACOSX_BUNDLE src/helper.cc)
  tuna_bundle(${helper} "Tuna Helper${name_suffix}" ".helper${plist_suffix}" true)
  add_dependencies(Tuna ${helper})
  add_custom_command(TARGET Tuna POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_directory
      "${CEF_TARGET_OUT_DIR}/Tuna Helper${name_suffix}.app"
      "${APP}/Contents/Frameworks/Tuna Helper${name_suffix}.app"
    VERBATIM)
endforeach()
