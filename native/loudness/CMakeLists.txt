cmake_minimum_required(VERSION 3.13)
project(shiki_loudness LANGUAGES C)

add_library(shiki_loudness SHARED shiki_loudness.c)
set_target_properties(shiki_loudness PROPERTIES
  C_STANDARD 11
  C_STANDARD_REQUIRED YES
  C_VISIBILITY_PRESET hidden)
target_compile_definitions(shiki_loudness PRIVATE SHIKI_LOUDNESS_BUILD)
if(NOT MSVC)
  target_link_libraries(shiki_loudness PRIVATE m)
endif()
