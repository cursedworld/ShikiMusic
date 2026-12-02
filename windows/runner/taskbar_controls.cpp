#include "taskbar_controls.h"

#include <dwmapi.h>

#include <algorithm>

// The Windows 10 SDK's GDI+ headers use unqualified min/max with NOMINMAX.
namespace Gdiplus {
using std::max;
using std::min;
}
#pragma warning(push)
#pragma warning(disable : 4458)
#include <gdiplus.h>
#pragma warning(pop)

#include <utility>

namespace {
constexpr UINT kFirstButton = 0x6B00;
constexpr const char* kActions[] = {"favorite", "previous", "toggle", "next"};
constexpr int kArtworkLimit = 128;
constexpr int kThumbnailWidth = 240;
constexpr int kThumbnailHeight = 135;
constexpr wchar_t kPreviewWindowClass[] = L"ShikiTaskbarPreview";

std::wstring Wide(const std::string& text) {
  const int count = MultiByteToWideChar(CP_UTF8, 0, text.data(),
                                      static_cast<int>(text.size()), nullptr, 0);
  if (count <= 0) return {};
  std::wstring result(static_cast<size_t>(count), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                      result.data(), count);
  return result;
}

template <class T>
const T* Value(const flutter::EncodableMap& values, const char* name) {
  const auto it = values.find(flutter::EncodableValue(name));
  return it == values.end() ? nullptr : std::get_if<T>(&it->second);
}

bool Flag(const flutter::EncodableMap& values, const char* name) {
  const auto* value = Value<bool>(values, name);
  return value && *value;
}

std::wstring Text(const flutter::EncodableMap& values, const char* name) {
  const auto* text = Value<std::string>(values, name);
  return text ? Wide(*text) : std::wstring{};
}

bool LightTaskbar() {
  DWORD light = 0;
  DWORD size = sizeof(light);
  RegGetValueW(HKEY_CURRENT_USER,
               L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
               L"SystemUsesLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &size);
  return light != 0;
}

HICON DrawButton(int kind, bool light) {
  using namespace Gdiplus;
  Bitmap bitmap(32, 32, PixelFormat32bppARGB);
  Graphics graphics(&bitmap);
  graphics.Clear(Color(0, 0, 0, 0));
  graphics.SetSmoothingMode(SmoothingModeAntiAlias);
  const Color foreground = light ? Color(255, 35, 35, 35)
                                 : Color(255, 240, 240, 240);
  Pen pen(foreground, 2.2f);
  pen.SetStartCap(LineCapRound);
  pen.SetEndCap(LineCapRound);
  SolidBrush brush(foreground);
  if (kind == 0 || kind == 1) {
    graphics.DrawEllipse(&pen, 5.0f, 5.0f, 22.0f, 22.0f);
    if (kind == 0) {
      graphics.DrawLine(&pen, 10.0f, 16.0f, 22.0f, 16.0f);
      graphics.DrawLine(&pen, 16.0f, 10.0f, 16.0f, 22.0f);
    } else {
      graphics.DrawLine(&pen, 10.0f, 16.0f, 14.0f, 20.0f);
      graphics.DrawLine(&pen, 14.0f, 20.0f, 22.0f, 11.0f);
    }
  } else if (kind == 2) {
    const Point points[] = {Point(23, 6), Point(9, 16), Point(23, 26)};
    graphics.FillPolygon(&brush, points, 3);
    graphics.FillRectangle(&brush, 5, 6, 3, 20);
  } else if (kind == 3) {
    const Point points[] = {Point(10, 5), Point(25, 16), Point(10, 27)};
    graphics.FillPolygon(&brush, points, 3);
  } else if (kind == 4) {
    graphics.FillRectangle(&brush, 8, 6, 5, 20);
    graphics.FillRectangle(&brush, 19, 6, 5, 20);
  } else {
    const Point points[] = {Point(9, 6), Point(23, 16), Point(9, 26)};
    graphics.FillPolygon(&brush, points, 3);
    graphics.FillRectangle(&brush, 24, 6, 3, 20);
  }
  HICON icon = nullptr;
  bitmap.GetHICON(&icon);
  return icon;
}

void DrawTrackThumbnail(Gdiplus::Graphics& graphics,
                        const std::wstring& title, const std::wstring& artist,
                        int art_width, int art_height, BYTE* art) {
  using namespace Gdiplus;
  const Color background(255, 32, 29, 33);
  const SolidBrush tile(Color(255, 55, 50, 57));
  const SolidBrush primary(Color(255, 249, 246, 249));
  const SolidBrush secondary(Color(255, 204, 198, 206));
  const RectF cover(12.0f, 21.5f, 92.0f, 92.0f);
  graphics.Clear(background);
  graphics.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
  graphics.FillRectangle(&tile, cover);
  if (art && art_width > 0 && art_height > 0) {
    // Flutter's rawRgba is premultiplied. The channel handler converts it to BGRA.
    Bitmap image(art_width, art_height, art_width * 4, PixelFormat32bppPARGB, art);
    const REAL side = static_cast<REAL>(std::min(art_width, art_height));
    graphics.SetInterpolationMode(InterpolationModeHighQualityBicubic);
    graphics.DrawImage(&image, cover, (art_width - side) / 2.0f,
                       (art_height - side) / 2.0f, side, side, UnitPixel);
  } else {
    const Font note_font(L"Segoe UI Symbol", 24.0f, FontStyleRegular, UnitPixel);
    StringFormat center;
    center.SetAlignment(StringAlignmentCenter);
    center.SetLineAlignment(StringAlignmentCenter);
    graphics.DrawString(L"\u266B", 1, &note_font, cover, &center, &secondary);
  }

  // Give a long title up to two lines, and keep the artist on a separate line.
  const Font title_font(L"Segoe UI", 18.0f, FontStyleBold, UnitPixel);
  const Font artist_font(L"Segoe UI", 14.0f, FontStyleRegular, UnitPixel);
  StringFormat wrap;
  wrap.SetFormatFlags(StringFormatFlagsLineLimit);
  wrap.SetTrimming(StringTrimmingEllipsisCharacter);
  RectF title_box(116.0f, 0.0f, 112.0f, 49.0f);
  RectF measured;
  graphics.MeasureString(title.c_str(), -1, &title_font, title_box, &wrap, &measured);
  title_box.Height = std::clamp(measured.Height + 1.0f, 24.0f, 49.0f);
  const REAL artist_height = artist.empty() ? 0.0f : 23.0f;
  title_box.Y = (kThumbnailHeight - title_box.Height - artist_height) / 2.0f;
  graphics.DrawString(title.c_str(), -1, &title_font, title_box, &wrap, &primary);
  if (!artist.empty()) {
    StringFormat single_line;
    single_line.SetFormatFlags(StringFormatFlagsNoWrap);
    single_line.SetTrimming(StringTrimmingEllipsisCharacter);
    const RectF artist_box(title_box.X, title_box.GetBottom() + 2.0f,
                          title_box.Width, artist_height);
    graphics.DrawString(artist.c_str(), -1, &artist_font, artist_box,
                        &single_line, &secondary);
  }
}
}  // namespace

TaskbarControls::TaskbarControls(HWND window, flutter::BinaryMessenger* messenger)
    : window_(window),
      created_message_(RegisterWindowMessageW(L"TaskbarButtonCreated")) {
  Gdiplus::GdiplusStartupInput input;
  if (Gdiplus::GdiplusStartup(&graphics_token_, &input, nullptr) == Gdiplus::Ok) {
    CreateIcons();
  }
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "shiki/taskbar_controls", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        const auto* values = call.arguments()
            ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
        if (call.method_name() == "preview") {
          if (!values && call.arguments() && !call.arguments()->IsNull()) {
            result->Error("invalid_arguments", "Expected track details or null");
            return;
          }
          UpdatePreview(values);
          result->Success();
          return;
        }
        if (call.method_name() != "update") {
          result->NotImplemented();
          return;
        }
        if (!values) {
          result->Error("invalid_arguments", "Expected playback state");
          return;
        }
        has_track_ = Flag(*values, "hasTrack");
        playing_ = Flag(*values, "playing");
        favorite_ = Flag(*values, "favorite");
        constexpr const char* names[] = {"favoriteTip", "previousTip", "playPauseTip", "nextTip"};
        for (size_t i = 0; i < tips_.size(); ++i) {
          const auto found = values->find(flutter::EncodableValue(names[i]));
          if (found != values->end()) {
            if (const auto* text = std::get_if<std::string>(&found->second)) {
              tips_[i] = Wide(*text);
            }
          }
        }
        UpdateButtons();
        result->Success();
      });
}

TaskbarControls::~TaskbarControls() {
  channel_->SetMethodCallHandler(nullptr);
  DestroyPreviewWindow();
  channel_.reset();
  if (taskbar_) taskbar_->Release();
  DestroyIcons();
  if (graphics_token_) Gdiplus::GdiplusShutdown(graphics_token_);
}

void TaskbarControls::DestroyIcons() {
  for (auto& icon : icons_) {
    if (icon) DestroyIcon(icon);
    icon = nullptr;
  }
}

void TaskbarControls::CreateIcons() {
  DestroyIcons();
  if (!graphics_token_) return;
  const bool light = LightTaskbar();
  for (size_t i = 0; i < icons_.size(); ++i) {
    icons_[i] = DrawButton(static_cast<int>(i), light);
  }
}

void TaskbarControls::ConnectTaskbar() {
  DestroyPreviewWindow();
  main_buttons_added_ = false;
  preview_unavailable_ = false;
  if (taskbar_) taskbar_->Release();
  taskbar_ = nullptr;
  if (FAILED(CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&taskbar_)))) return;
  if (FAILED(taskbar_->HrInit())) {
    taskbar_->Release();
    taskbar_ = nullptr;
    return;
  }
  RefreshPreview();
  if (!preview_window_) UpdateButtons();
}

void TaskbarControls::UpdateButtons() {
  if (!taskbar_) return;
  if (preview_window_) {
    SetButtons(preview_window_, true);
  } else if (SetButtons(window_, main_buttons_added_)) {
    main_buttons_added_ = true;
  }
}

bool TaskbarControls::SetButtons(HWND target, bool added) {
  THUMBBUTTON buttons[4]{};
  const HICON selected[] = {icons_[favorite_ ? 1 : 0], icons_[2],
                            icons_[playing_ ? 4 : 3], icons_[5]};
  for (UINT i = 0; i < ARRAYSIZE(buttons); ++i) {
    buttons[i].dwMask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
    buttons[i].iId = kFirstButton + i;
    buttons[i].hIcon = selected[i];
    buttons[i].dwFlags = has_track_ ? THBF_ENABLED : THBF_DISABLED;
    wcsncpy_s(buttons[i].szTip, tips_[i].c_str(), _TRUNCATE);
  }
  const HRESULT status = added
      ? taskbar_->ThumbBarUpdateButtons(target, ARRAYSIZE(buttons), buttons)
      : taskbar_->ThumbBarAddButtons(target, ARRAYSIZE(buttons), buttons);
  return SUCCEEDED(status);
}

bool TaskbarControls::CreatePreviewWindow() {
  // The main HWND must keep its default DWM thumbnail for Alt+Tab. Register a
  // hidden tool window as the only tab in its taskbar group instead.
  // https://learn.microsoft.com/windows/win32/api/shobjidl_core/nf-shobjidl_core-itaskbarlist3-registertab
  const auto instance = GetModuleHandleW(nullptr);
  WNDCLASSW window_class{};
  window_class.hInstance = instance;
  window_class.lpfnWndProc = PreviewWindowProc;
  window_class.lpszClassName = kPreviewWindowClass;
  window_class.hIcon = reinterpret_cast<HICON>(
      GetClassLongPtrW(window_, GCLP_HICON));
  if (!RegisterClassW(&window_class) &&
      GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return false;

  wchar_t title[256]{};
  GetWindowTextW(window_, title, ARRAYSIZE(title));
  const HWND preview = CreateWindowExW(
      WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, kPreviewWindowClass, title,
      WS_POPUP | WS_CAPTION | WS_SYSMENU, -32000, -32000, 1, 1,
      nullptr, nullptr, instance, this);
  if (!preview) return false;

  const BOOL iconic = TRUE;
  if (FAILED(DwmSetWindowAttribute(preview, DWMWA_HAS_ICONIC_BITMAP,
                                   &iconic, sizeof(iconic))) ||
      FAILED(DwmSetWindowAttribute(preview, DWMWA_FORCE_ICONIC_REPRESENTATION,
                                   &iconic, sizeof(iconic))) ||
      FAILED(taskbar_->RegisterTab(preview, window_))) {
    DestroyWindow(preview);
    return false;
  }
  preview_window_ = preview;
  // Large taskbar Peek uses the main window; only the small card is custom.
  // https://learn.microsoft.com/windows/win32/api/shobjidl_core/ne-shobjidl_core-stpflag
  if (FAILED(taskbar_->SetTabProperties(preview, STPF_USEAPPPEEKALWAYS)) ||
      FAILED(taskbar_->SetTabOrder(preview, nullptr)) ||
      !SetButtons(preview, false)) {
    DestroyPreviewWindow();
    return false;
  }
  taskbar_->SetTabActive(preview, window_, 0);
  return true;
}

void TaskbarControls::DestroyPreviewWindow() {
  const HWND preview = std::exchange(preview_window_, nullptr);
  if (!preview) return;
  SetWindowLongPtrW(preview, GWLP_USERDATA, 0);
  if (taskbar_) taskbar_->UnregisterTab(preview);
  DestroyWindow(preview);
}

LRESULT CALLBACK TaskbarControls::PreviewWindowProc(
    HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == WM_NCCREATE) {
    const auto* create = reinterpret_cast<const CREATESTRUCTW*>(lparam);
    SetWindowLongPtrW(window, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(create->lpCreateParams));
  }
  auto* controls = reinterpret_cast<TaskbarControls*>(
      GetWindowLongPtrW(window, GWLP_USERDATA));
  if (controls) {
    switch (message) {
      case WM_DWMSENDICONICTHUMBNAIL:
        controls->SendThumbnail(window, HIWORD(lparam), LOWORD(lparam));
        return 0;
      case WM_COMMAND:
        if (controls->HandleMessage(message, wparam, lparam)) return 0;
        break;
      case WM_ACTIVATE:
        if (LOWORD(wparam) != WA_INACTIVE) {
          if (IsIconic(controls->window_)) ShowWindow(controls->window_, SW_RESTORE);
          SetForegroundWindow(controls->window_);
        }
        return 0;
      case WM_SYSCOMMAND:
      case WM_CLOSE:
        PostMessageW(controls->window_, message, wparam, lparam);
        return 0;
    }
  }
  return DefWindowProcW(window, message, wparam, lparam);
}

void TaskbarControls::RefreshPreview() {
  if (!taskbar_) return;
  if (!has_preview_) {
    if (preview_window_) {
      DestroyPreviewWindow();
      UpdateButtons();
    }
    return;
  }
  if (!preview_window_ && !preview_unavailable_) {
    // If Explorer rejects the card, keep the regular preview and its buttons.
    preview_unavailable_ = !CreatePreviewWindow();
  }
  // Ask for fresh pixels only on track changes, not on playback progress.
  if (preview_window_) DwmInvalidateIconicBitmaps(preview_window_);
}

void TaskbarControls::UpdatePreview(const flutter::EncodableMap* values) {
  artwork_bgra_.clear();
  artwork_width_ = artwork_height_ = 0;
  has_preview_ = values && graphics_token_;
  if (!has_preview_) {
    preview_title_.clear();
    preview_artist_.clear();
    RefreshPreview();
    return;
  }
  preview_title_ = Text(*values, "title");
  preview_artist_ = Text(*values, "artist");
  const auto* width = Value<int32_t>(*values, "width");
  const auto* height = Value<int32_t>(*values, "height");
  const auto* rgba = Value<std::vector<uint8_t>>(*values, "rgba");
  if (width && height && rgba && *width > 0 && *height > 0 &&
      *width <= kArtworkLimit && *height <= kArtworkLimit &&
      rgba->size() == static_cast<size_t>(*width * *height * 4)) {
    artwork_width_ = *width;
    artwork_height_ = *height;
    artwork_bgra_ = *rgba;
    for (size_t i = 0; i < artwork_bgra_.size(); i += 4) {
      std::swap(artwork_bgra_[i], artwork_bgra_[i + 2]);
    }
  }
  RefreshPreview();
}

void TaskbarControls::SendThumbnail(HWND target, int max_width, int max_height) {
  const int width = std::min({max_width, max_height * 16 / 9, kThumbnailWidth * 2});
  const int height = width * 9 / 16;
  if (width <= 0 || height <= 0) return;

  // Use a 32-bit top-down bitmap, independent of display depth.
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  void* pixels = nullptr;
  const HBITMAP handle =
      CreateDIBSection(nullptr, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
  if (!handle) return;
  {
    Gdiplus::Bitmap bitmap(width, height, width * 4, PixelFormat32bppARGB,
                           static_cast<BYTE*>(pixels));
    Gdiplus::Graphics graphics(&bitmap);
    graphics.ScaleTransform(static_cast<float>(width) / kThumbnailWidth,
                            static_cast<float>(height) / kThumbnailHeight);
    DrawTrackThumbnail(graphics, preview_title_, preview_artist_,
                       artwork_width_, artwork_height_, artwork_bgra_.data());
  }
  DwmSetIconicThumbnail(target, handle, 0);
  DeleteObject(handle);  // DWM keeps its own copy.
}

bool TaskbarControls::HandleMessage(UINT message, WPARAM wparam, LPARAM lparam) {
  if (created_message_ != 0 && message == created_message_) {
    // Explorer may have restarted; create a fresh COM connection and toolbar.
    ConnectTaskbar();
    return true;
  }
  if (message == WM_THEMECHANGED || message == WM_SYSCOLORCHANGE ||
      message == WM_SETTINGCHANGE) {
    CreateIcons();
    UpdateButtons();
  }
  if (message != WM_COMMAND || HIWORD(wparam) != THBN_CLICKED) return false;
  const UINT id = LOWORD(wparam);
  if (id < kFirstButton || id >= kFirstButton + 4) return false;
  if (has_track_) {
    channel_->InvokeMethod("action", std::make_unique<flutter::EncodableValue>(
        kActions[id - kFirstButton]));
  }
  return true;
}
