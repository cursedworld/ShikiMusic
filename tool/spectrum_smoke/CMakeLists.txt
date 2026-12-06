cmake_minimum_required(VERSION 3.14)
project(shiki_spectrum_smoke LANGUAGES CXX)

add_executable(shiki_spectrum_smoke
  spectrum_smoke.cpp
  ../../windows/runner/process_spectrum.cpp
  ../../windows/runner/runner.exe.manifest)
target_compile_features(shiki_spectrum_smoke PRIVATE cxx_std_17)
target_compile_definitions(shiki_spectrum_smoke PRIVATE NOMINMAX)
target_include_directories(shiki_spectrum_smoke PRIVATE ../../windows/runner)
target_link_libraries(shiki_spectrum_smoke PRIVATE mmdevapi ole32 winmm)
