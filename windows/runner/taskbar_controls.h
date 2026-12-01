#ifndef RUNNER_TASKBAR_CONTROLS_H_
#define RUNNER_TASKBAR_CONTROLS_H_

#include <windows.h>
#include <shobjidl.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <array>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

// Windows thumbnail toolbar, independent of window activation/lifecycle.
class TaskbarControls {
 public:
  TaskbarControls(HWND window, flutter::BinaryMessenger* messenger);
  ~TaskbarControls();
  bool HandleMessage(UINT message, WPARAM wparam, LPARAM lparam);
  bool ready() const { return added_; }

 private:
  void ConnectTaskbar();
  void UpdateButtons();
  void UpdatePreview(const flutter::EncodableMap* values);
  bool SetCustomThumbnail(bool enabled);
  void SendThumbnail(int max_width, int max_height);
  void CreateIcons();
  void DestroyIcons();

  HWND window_;
  UINT created_message_;
  ITaskbarList3* taskbar_ = nullptr;
  bool added_ = false;
  bool has_track_ = false;
  bool playing_ = false;
  bool favorite_ = false;
  bool custom_thumbnail_ = false;
  std::wstring preview_title_;
  std::wstring preview_artist_;
  int artwork_width_ = 0;
  int artwork_height_ = 0;
  std::vector<uint8_t> artwork_bgra_;
  ULONG_PTR graphics_token_ = 0;
  std::array<HICON, 6> icons_{};
  std::array<std::wstring, 4> tips_{
      L"Add to favorites", L"Previous track", L"Play", L"Next track"};
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_TASKBAR_CONTROLS_H_
