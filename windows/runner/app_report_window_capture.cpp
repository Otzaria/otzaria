#include <windows.h>
#include <d3d11_4.h>
#include <dwmapi.h>
#include <roapi.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Capture.h>
#include <winrt/Windows.Graphics.DirectX.Direct3D11.h>

#include <chrono>
#include <condition_variable>
#include <memory>
#include <mutex>
#include <thread>

#include "app_report_capture_pixels.h"
#include "webview_backend.h"

namespace {
using namespace winrt::Windows::Graphics::Capture;
using winrt::Windows::Graphics::DirectX::DirectXPixelFormat;
using winrt::Windows::Graphics::DirectX::Direct3D11::IDirect3DDevice;
using Clock = std::chrono::steady_clock;
constexpr uint64_t kMaxSourcePixels = 32 * 1024 * 1024;

unsigned long WindowsBuildNumber() {
  using RtlGetVersionFn = LONG(WINAPI*)(PRTL_OSVERSIONINFOW);
  const auto ntdll = GetModuleHandleW(L"ntdll.dll");
  const auto get_version = ntdll ? reinterpret_cast<RtlGetVersionFn>(
      GetProcAddress(ntdll, "RtlGetVersion")) : nullptr;
  RTL_OSVERSIONINFOW version{};
  version.dwOSVersionInfoSize = sizeof(version);
  return get_version && get_version(&version) == 0 ? version.dwBuildNumber : 0;
}

struct Apartment {
  Apartment() { winrt::check_hresult(RoInitialize(RO_INIT_MULTITHREADED)); }
  ~Apartment() { RoUninitialize(); }
};

struct Capture {
  Direct3D11CaptureFramePool pool{nullptr};
  GraphicsCaptureSession session{nullptr};
  ~Capture() {
    // Cleanup must not throw across the FFI boundary, including on device loss.
    try { if (session) session.Close(); } catch (...) {}
    try { if (pool) pool.Close(); } catch (...) {}
  }
};

struct FrameState {
  std::mutex mutex;
  std::condition_variable changed;
  Direct3D11CaptureFrame frame{nullptr};
  HRESULT error = S_OK;
  bool done = false;
};

struct Unmap {
  ID3D11DeviceContext* context;
  ID3D11Texture2D* texture;
  ~Unmap() { context->Unmap(texture, 0); }
};

bool OwnWindow(HWND window) {
  DWORD pid = 0;
  const DWORD thread = GetWindowThreadProcessId(window, &pid);
  return thread != 0 && pid == GetCurrentProcessId() &&
         thread != GetCurrentThreadId() && GetAncestor(window, GA_ROOT) == window &&
         IsWindowVisible(window) && !IsIconic(window);
}
}  // namespace

// Called only by a Dart worker isolate. No UI-thread COM, waits or pixel work.
extern "C" __declspec(dllexport) int32_t OtzariaCaptureWindowRgba(
    intptr_t window_id, int32_t max_width, int32_t max_height, uint8_t* rgba,
    uint32_t capacity, int32_t* result) noexcept {
  if (result == nullptr || rgba == nullptr) return E_POINTER;
  result[0] = result[1] = 0;
  result[2] = 1;
  const auto window = reinterpret_cast<HWND>(window_id);
  if (!OwnWindow(window)) return E_ACCESSDENIED;
  if (max_width <= 0 || max_width > 1920 || max_height <= 0 || max_height > 1080) {
    return E_INVALIDARG;
  }
  // Old capture pools can fail-fast during Close (#4211, #6999).
  // Reject before creating any WinRT object, including if the build is unknown.
  if (!otzaria::IsGraphicsCaptureSafe(WindowsBuildNumber())) return E_NOTIMPL;
  try {
    const auto deadline = Clock::now() + std::chrono::seconds(2);
    result[2] = 2;
    Apartment apartment;
    result[2] = 3;
    winrt::com_ptr<ID3D11Device> d3d;
    winrt::com_ptr<ID3D11DeviceContext> context;
    winrt::check_hresult(D3D11CreateDevice(
        nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT,
        nullptr, 0, D3D11_SDK_VERSION, d3d.put(), nullptr, context.put()));
    // The free-threaded capture pool also uses this immediate context.
    context.as<ID3D11Multithread>()->SetMultithreadProtected(TRUE);
    const auto dxgi = d3d.as<IDXGIDevice>();
    winrt::com_ptr<::IInspectable> inspectable;
    winrt::check_hresult(CreateDirect3D11DeviceFromDXGIDevice(dxgi.get(), inspectable.put()));
    const auto device = inspectable.as<IDirect3DDevice>();
    result[2] = 4;
    const auto interop = winrt::get_activation_factory<GraphicsCaptureItem, IGraphicsCaptureItemInterop>();
    GraphicsCaptureItem item{nullptr};
    winrt::check_hresult(interop->CreateForWindow(
        window, winrt::guid_of<GraphicsCaptureItem>(), winrt::put_abi(item)));
    const auto size = item.Size();
    if (size.Width <= 0 || size.Height <= 0 ||
        static_cast<uint64_t>(size.Width) * size.Height > kMaxSourcePixels) {
      return E_BOUNDS;
    }
    RECT bounds{};
    winrt::check_bool(GetWindowRect(window, &bounds));
    RECT extended{};
    if (SUCCEEDED(DwmGetWindowAttribute(window, DWMWA_EXTENDED_FRAME_BOUNDS,
                                       &extended, sizeof(extended))) &&
        extended.right - extended.left == size.Width &&
        extended.bottom - extended.top == size.Height) {
      bounds = extended;
    }
    if (bounds.right - bounds.left != size.Width ||
        bounds.bottom - bounds.top != size.Height) return HRESULT_FROM_WIN32(ERROR_RETRY);
    RECT client{};
    POINT origin{};
    winrt::check_bool(GetClientRect(window, &client));
    winrt::check_bool(ClientToScreen(window, &origin));
    const int left = origin.x - bounds.left;
    const int top = origin.y - bounds.top;
    const int width = client.right - client.left;
    const int height = client.bottom - client.top;
    if (left < 0 || top < 0 || width <= 0 || height <= 0 ||
        left + width > size.Width || top + height > size.Height) return E_BOUNDS;
    const auto output = otzaria::report_capture::FitSize(width, height, max_width, max_height);
    if (static_cast<uint64_t>(output.width) * output.height * 4 > capacity) return E_BOUNDS;

    result[2] = 5;
    auto state = std::make_shared<FrameState>();
    Capture capture;
    capture.pool = Direct3D11CaptureFramePool::CreateFreeThreaded(
        device, DirectXPixelFormat::B8G8R8A8UIntNormalized, 1, size);
    capture.session = capture.pool.CreateCaptureSession(item);
    if (const auto cursor = capture.session.try_as<IGraphicsCaptureSession2>()) {
      cursor.IsCursorCaptureEnabled(false);
    }
    const auto frames = capture.pool.FrameArrived(winrt::auto_revoke,
        [state](auto const& pool, auto const&) {
          const std::lock_guard<std::mutex> lock(state->mutex);
          if (state->done) return;
          try {
            state->frame = pool.TryGetNextFrame();
            if (!state->frame) return;
          } catch (...) { state->error = winrt::to_hresult(); }
          state->done = true;
          state->changed.notify_one();
        });
    const auto closed = item.Closed(winrt::auto_revoke, [state](auto const&, auto const&) {
      const std::lock_guard<std::mutex> lock(state->mutex);
      if (state->done) return;
      state->error = HRESULT_FROM_WIN32(ERROR_INVALID_WINDOW_HANDLE);
      state->done = true;
      state->changed.notify_one();
    });
    capture.session.StartCapture();
    result[2] = 6;
    Direct3D11CaptureFrame frame{nullptr};
    {
      std::unique_lock<std::mutex> lock(state->mutex);
      if (!state->changed.wait_until(lock, deadline, [&] { return state->done; })) {
        state->done = true;
        return HRESULT_FROM_WIN32(WAIT_TIMEOUT);
      }
      winrt::check_hresult(state->error);
      frame = std::move(state->frame);
    }
    if (!OwnWindow(window)) return E_ACCESSDENIED;
    const auto content = frame.ContentSize();
    RECT latest{};
    winrt::check_bool(GetClientRect(window, &latest));
    if (content.Width != size.Width || content.Height != size.Height ||
        latest.right - latest.left != width || latest.bottom - latest.top != height) {
      return HRESULT_FROM_WIN32(ERROR_RETRY);
    }
    result[2] = 7;
    winrt::com_ptr<ID3D11Texture2D> texture;
    const auto access = frame.Surface().as<::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess>();
    winrt::check_hresult(access->GetInterface(__uuidof(ID3D11Texture2D), texture.put_void()));
    D3D11_TEXTURE2D_DESC desc{};
    texture->GetDesc(&desc);
    if (desc.Width < static_cast<UINT>(size.Width) || desc.Height < static_cast<UINT>(size.Height) ||
        static_cast<uint64_t>(desc.Width) * desc.Height > kMaxSourcePixels ||
        desc.Format != DXGI_FORMAT_B8G8R8A8_UNORM) return E_BOUNDS;
    desc.BindFlags = desc.MiscFlags = 0;
    desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    desc.Usage = D3D11_USAGE_STAGING;
    desc.MipLevels = desc.ArraySize = 1;
    desc.SampleDesc = {1, 0};
    winrt::com_ptr<ID3D11Texture2D> staging;
    winrt::check_hresult(d3d->CreateTexture2D(&desc, nullptr, staging.put()));
    context->CopyResource(staging.get(), texture.get());
    D3D11_MAPPED_SUBRESOURCE mapped{};
    HRESULT status;
    while ((status = context->Map(staging.get(), 0, D3D11_MAP_READ,
                                  D3D11_MAP_FLAG_DO_NOT_WAIT, &mapped)) == DXGI_ERROR_WAS_STILL_DRAWING) {
      if (Clock::now() >= deadline) return HRESULT_FROM_WIN32(WAIT_TIMEOUT);
      std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    winrt::check_hresult(status);
    const Unmap unmap{context.get(), staging.get()};
    if (mapped.RowPitch < desc.Width * 4) return E_BOUNDS;
    result[2] = 8;
    otzaria::report_capture::CopyPixels(static_cast<const uint8_t*>(mapped.pData),
        mapped.RowPitch, left, top, {width, height}, output, rgba);
    result[0] = output.width;
    result[1] = output.height;
    return S_OK;
  } catch (...) {
    return winrt::to_hresult();
  }
}
