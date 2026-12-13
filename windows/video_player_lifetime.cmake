# Local lifetime fixes for video_player_win 2.3.11. Build from private copies;
# never write through Flutter's plugin symlink into the shared Pub cache.
function(shiki_replace_once old new)
  string(FIND "${code}" "${old}" first)
  string(FIND "${code}" "${old}" last REVERSE)
  if(first EQUAL -1 OR NOT first EQUAL last)
    message(FATAL_ERROR "Review the video_player_win lifetime fix for ${source}")
  endif()
  string(REPLACE "${old}" "${new}" code "${code}")
  set(code "${code}" PARENT_SCOPE)
endfunction()

function(shiki_fix_video_lifetime)
  set(target video_player_win_plugin)
  get_target_property(dir ${target} SOURCE_DIR)
  get_target_property(sources ${target} SOURCES)
  target_include_directories(${target} PRIVATE "${dir}")
  foreach(source IN ITEMS my_grabber_player.cpp video_player_win_plugin.cpp)
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${dir}/${source}")
    file(READ "${dir}/${source}" code)
    if(source STREQUAL "my_grabber_player.cpp")
      # The local com_ptr owns the source through the callback, which takes
      # another reference when it assigns m_pMediaSource.
      shiki_replace_once("pMediaSource->AddRef();" "")
    else()
      # Flutter borrows TextureVariant until unregister completes on the
      # raster thread. Keep its descriptor independent of the decoder.
      shiki_replace_once("FlutterDesktopGpuSurfaceDescriptor texture_buffer;" [=[
  std::shared_ptr<FlutterDesktopGpuSurfaceDescriptor> surface =
      std::make_shared<FlutterDesktopGpuSurfaceDescriptor>();
  FlutterDesktopGpuSurfaceDescriptor& texture_buffer = *surface;
  std::shared_ptr<flutter::TextureVariant> registered_texture;]=])
      shiki_replace_once("flutter::TextureVariant* texture = new flutter::TextureVariant("
        "data->registered_texture = std::make_shared<flutter::TextureVariant>(")
      shiki_replace_once("[=](size_t width, size_t height)"
        "[surface = data->surface](size_t width, size_t height)")
      shiki_replace_once("return &data->texture_buffer;" "return surface.get();")
      shiki_replace_once("RegisterTexture(texture);"
        "RegisterTexture(data->registered_texture.get());")
      shiki_replace_once("texture_registar_->UnregisterTexture(data->textureId);" [=[texture_registar_->UnregisterTexture(
        data->textureId, [texture = std::move(data->registered_texture)] {});]=])
    endif()
    set(copy "${CMAKE_CURRENT_BINARY_DIR}/shiki_video/${source}")
    if(EXISTS "${copy}")
      file(READ "${copy}" previous)
    endif()
    if(NOT "${previous}" STREQUAL "${code}")
      file(WRITE "${copy}" "${code}")
    endif()
    list(REMOVE_ITEM sources "${source}")
    list(APPEND sources "${copy}")
  endforeach()
  set_property(TARGET ${target} PROPERTY SOURCES "${sources}")
endfunction()

shiki_fix_video_lifetime()
