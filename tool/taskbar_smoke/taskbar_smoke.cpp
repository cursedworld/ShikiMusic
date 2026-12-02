// Native smoke: uses its own minimized window and a fake Dart messenger.
// Never opens the player's library or changes another application's windows.
#include "taskbar_controls.h"

#include <dwmapi.h>

#include <iostream>
#include <vector>

namespace {
TaskbarControls* controls = nullptr;
LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  if (controls && controls->HandleMessage(message, wparam, lparam)) return 0;
  return DefWindowProc(window, message, wparam, lparam);
}

class Messenger : public flutter::BinaryMessenger {
 public:
  flutter::BinaryMessageHandler handler;
  mutable std::vector<std::string> actions;

  void Send(const std::string&, const uint8_t* data, size_t length,
            flutter::BinaryReply reply = nullptr) const override {
    auto call = flutter::StandardMethodCodec::GetInstance().DecodeMethodCall(data, length);
    if (call && call->method_name() == "action" && call->arguments()) {
      if (const auto* action = std::get_if<std::string>(call->arguments())) actions.push_back(*action);
    }
    if (reply) reply(nullptr, 0);
  }

  void SetMessageHandler(const std::string&, flutter::BinaryMessageHandler callback) override {
    handler = std::move(callback);
  }

  bool Call(const char* method, std::unique_ptr<flutter::EncodableValue> args) {
    const flutter::MethodCall<flutter::EncodableValue> call(method, std::move(args));
    auto data = flutter::StandardMethodCodec::GetInstance().EncodeMethodCall(call);
    bool success = false;
    handler(data->data(), data->size(), [&](const uint8_t* reply, size_t size) {
      success = reply && size > 0 && reply[0] == 0;
    });
    return success;
  }

  bool State(bool enabled, bool playing, bool favorite) {
    flutter::EncodableMap state{
      {flutter::EncodableValue("hasTrack"), flutter::EncodableValue(enabled)},
      {flutter::EncodableValue("playing"), flutter::EncodableValue(playing)},
      {flutter::EncodableValue("favorite"), flutter::EncodableValue(favorite)},
    };
    return Call("update", std::make_unique<flutter::EncodableValue>(state));
  }

  bool Preview(const char* title) {
    if (!title) return Call("preview", nullptr);
    using Value = flutter::EncodableValue;
    return Call("preview", std::make_unique<Value>(flutter::EncodableMap{
        {Value("title"), Value(title)},
        {Value("artist"), Value("Fixture artist")},
        {Value("width"), Value(1)},
        {Value("height"), Value(1)},
        {Value("rgba"), Value(std::vector<uint8_t>{20, 80, 240, 255})},
    }));
  }
};

HWND FindPreviewWindow() {
  return FindWindowW(L"ShikiTaskbarPreview", L"ShikiMusic taskbar check");
}

bool AcceptsIconicBitmap(HWND window) {
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = 1;
  info.bmiHeader.biHeight = -1;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  void* pixel = nullptr;
  const auto bitmap = CreateDIBSection(nullptr, &info, DIB_RGB_COLORS, &pixel,
                                       nullptr, 0);
  if (!bitmap) return false;
  *static_cast<DWORD*>(pixel) = 0xFF142850;
  const auto status = DwmSetIconicThumbnail(window, bitmap, 0);
  DeleteObject(bitmap);
  return SUCCEEDED(status);
}

bool CheckSeparatePreview(HWND window, TaskbarControls& toolbar,
                          Messenger& messenger) {
  if (!messenger.Preview("First track")) return false;
  const LPARAM request_size = MAKELPARAM(135, 240);
  if (toolbar.HandleMessage(WM_DWMSENDICONICTHUMBNAIL, 0, request_size)) {
    std::cerr << "Main window overrides the system preview used by Alt+Tab\n";
    return false;
  }
  const HWND preview = FindPreviewWindow();
  if (!preview || preview == window || IsWindowVisible(preview) ||
      !(GetWindowLongPtrW(preview, GWL_EXSTYLE) & WS_EX_TOOLWINDOW)) {
    std::cerr << "Expected a hidden taskbar-only thumbnail window\n";
    return false;
  }
  if (!AcceptsIconicBitmap(preview)) {
    std::cerr << "DWM rejected a bitmap for the taskbar-only window\n";
    return false;
  }
  SendMessageW(preview, WM_DWMSENDICONICTHUMBNAIL, 0, request_size);
  if (!toolbar.ready() || !messenger.Preview("Second track") ||
      FindPreviewWindow() != preview || !IsIconic(window)) return false;

  messenger.actions.clear();
  for (UINT id = 0x6B00; id < 0x6B04; ++id) {
    SendMessageW(preview, WM_COMMAND, MAKEWPARAM(id, THBN_CLICKED), 0);
  }
  const std::vector<std::string> expected{"favorite", "previous", "toggle", "next"};
  if (messenger.actions != expected || !IsIconic(window)) return false;
  if (!messenger.Preview(nullptr) || IsWindow(preview) || !toolbar.ready()) {
    std::cerr << "Clearing the track did not restore the normal taskbar preview\n";
    return false;
  }
  if (!messenger.Preview("Third track") || !FindPreviewWindow()) return false;
  // Replay Explorer's notification without restarting the user's shell.
  SendMessageW(window, RegisterWindowMessageW(L"TaskbarButtonCreated"), 0, 0);
  const HWND reconnected = FindPreviewWindow();
  if (!reconnected || !toolbar.ready() ||
      toolbar.HandleMessage(WM_DWMSENDICONICTHUMBNAIL, 0, request_size)) {
    std::cerr << "Taskbar reconnection lost the separate track preview\n";
    return false;
  }
  SendMessageW(reconnected, WM_CLOSE, 0, 0);
  MSG close{};
  if (!PeekMessageW(&close, window, WM_CLOSE, WM_CLOSE, PM_REMOVE)) {
    std::cerr << "Closing the thumbnail did not reach the main window\n";
    return false;
  }
  return true;
}

bool Run(HWND window) {
  Messenger messenger;
  {
    TaskbarControls toolbar(window, &messenger);
    controls = &toolbar;
    ShowWindow(window, SW_SHOWMINNOACTIVE);
    const ULONGLONG deadline = GetTickCount64() + 5000;
    while (!toolbar.ready() && GetTickCount64() < deadline) {
      MSG message;
      while (PeekMessage(&message, nullptr, 0, 0, PM_REMOVE)) {
        TranslateMessage(&message);
        DispatchMessage(&message);
      }
      MsgWaitForMultipleObjects(0, nullptr, FALSE, 20, QS_ALLINPUT);
    }
    if (!toolbar.ready()) {
      std::cerr << "Thumbnail toolbar was not created by Explorer\n";
      controls = nullptr;
      return false;
    }
    if (!messenger.State(true, false, false)) return false;
    for (UINT id = 0x6B00; id < 0x6B04; ++id) {
      SendMessage(window, WM_COMMAND, MAKEWPARAM(id, THBN_CLICKED), 0);
    }
    const std::vector<std::string> expected{"favorite", "previous", "toggle", "next"};
    if (messenger.actions != expected || !IsIconic(window)) return false;
    if (!messenger.State(false, true, true)) return false;
    SendMessage(window, WM_COMMAND, MAKEWPARAM(0x6B03, THBN_CLICKED), 0);
    if (messenger.actions != expected) return false;
    SendMessage(window, WM_THEMECHANGED, 0, 0);
    const DWORD resources = GetGuiResources(GetCurrentProcess(), GR_GDIOBJECTS);
    for (int i = 0; i < 50; ++i) {
      if (!messenger.State(true, i % 2 == 0, i % 3 == 0)) return false;
    }
    if (!toolbar.ready() || !IsIconic(window) ||
        GetGuiResources(GetCurrentProcess(), GR_GDIOBJECTS) > resources + 2) return false;
    if (!CheckSeparatePreview(window, toolbar, messenger)) {
      controls = nullptr;
      return false;
    }
    controls = nullptr;
  }
  if (messenger.handler || FindPreviewWindow()) return false;
  std::cout << "PASS: Explorer toolbar, taskbar-only track preview, four actions, disabled state, icon updates, minimized window, cleanup\n";
  return true;
}
}  // namespace

int main() {
  CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  WNDCLASS window_class{};
  window_class.lpfnWndProc = WindowProc;
  window_class.hInstance = GetModuleHandle(nullptr);
  window_class.lpszClassName = L"ShikiTaskbarSmoke";
  RegisterClass(&window_class);
  HWND window = CreateWindowEx(WS_EX_APPWINDOW | WS_EX_NOACTIVATE,
      window_class.lpszClassName, L"ShikiMusic taskbar check", WS_OVERLAPPEDWINDOW,
      GetSystemMetrics(SM_CXSCREEN) - 340, 60, 320, 240, nullptr,
      nullptr, window_class.hInstance, nullptr);
  const bool success = window && Run(window);
  controls = nullptr;
  if (window) DestroyWindow(window);
  UnregisterClass(window_class.lpszClassName, window_class.hInstance);
  CoUninitialize();
  return success ? 0 : 1;
}
