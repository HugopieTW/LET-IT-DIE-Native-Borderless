#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d9.h>

#include <cstdarg>
#include <cstdio>

extern "C" IMAGE_DOS_HEADER __ImageBase;

namespace {

HMODULE g_real_d3d9 = nullptr;
volatile LONG g_borderless_worker_started = 0;
constexpr char kModVersion[] = "0.1.0-beta.1";

using ResetFunction = HRESULT (STDMETHODCALLTYPE*)(IDirect3DDevice9*, D3DPRESENT_PARAMETERS*);
ResetFunction g_original_reset = nullptr;

void Log(const char* format, ...)
{
    char log_path[MAX_PATH] = {};
    char app_data[MAX_PATH] = {};
    const DWORD app_data_length = GetEnvironmentVariableA("LOCALAPPDATA", app_data, MAX_PATH);
    if (app_data_length && app_data_length < MAX_PATH) {
        char log_directory[MAX_PATH] = {};
        if (sprintf_s(log_directory, "%s\\LET IT DIE Native Borderless", app_data) > 0) {
            CreateDirectoryA(log_directory, nullptr);
            sprintf_s(log_path, "%s\\lid-native-borderless.log", log_directory);
        }
    }

    if (!log_path[0]) {
        char module_path[MAX_PATH] = {};
        if (!GetModuleFileNameA(reinterpret_cast<HMODULE>(&__ImageBase), module_path, MAX_PATH)) {
            return;
        }
        char* slash = strrchr(module_path, '\\');
        if (!slash) {
            return;
        }
        strcpy_s(slash + 1, MAX_PATH - static_cast<size_t>(slash + 1 - module_path),
                 "lid-native-borderless.log");
        strcpy_s(log_path, module_path);
    }

    FILE* file = nullptr;
    if (fopen_s(&file, log_path, "a") != 0 || !file) {
        return;
    }

    SYSTEMTIME now = {};
    GetLocalTime(&now);
    std::fprintf(file, "[%04u-%02u-%02u %02u:%02u:%02u] ", now.wYear, now.wMonth, now.wDay,
                 now.wHour, now.wMinute, now.wSecond);

    va_list args;
    va_start(args, format);
    std::vfprintf(file, format, args);
    va_end(args);

    std::fputc('\n', file);
    std::fclose(file);
}

bool LoadRealD3D9()
{
    if (g_real_d3d9) {
        return true;
    }

    wchar_t system_directory[MAX_PATH] = {};
    const UINT length = GetSystemDirectoryW(system_directory, MAX_PATH);
    if (!length || length >= MAX_PATH - 10) {
        return false;
    }

    wcscat_s(system_directory, L"\\d3d9.dll");
    g_real_d3d9 = LoadLibraryW(system_directory);
    return g_real_d3d9 != nullptr;
}

template <typename T>
T RealProc(const char* name)
{
    if (!LoadRealD3D9()) {
        return nullptr;
    }
    return reinterpret_cast<T>(GetProcAddress(g_real_d3d9, name));
}

bool IsBorderlessFullscreen(HWND window)
{
    if (!IsWindow(window)) {
        return false;
    }

    const LONG_PTR style = GetWindowLongPtrW(window, GWL_STYLE);
    if ((style & (WS_CAPTION | WS_THICKFRAME)) != 0) {
        return false;
    }

    MONITORINFO monitor_info = {};
    monitor_info.cbSize = sizeof(monitor_info);
    const HMONITOR monitor = MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
    if (!monitor || !GetMonitorInfoW(monitor, &monitor_info)) {
        return false;
    }

    RECT window_bounds = {};
    if (!GetWindowRect(window, &window_bounds)) {
        return false;
    }

    const RECT& monitor_bounds = monitor_info.rcMonitor;
    return window_bounds.left == monitor_bounds.left &&
           window_bounds.top == monitor_bounds.top &&
           window_bounds.right == monitor_bounds.right &&
           window_bounds.bottom == monitor_bounds.bottom;
}

bool ApplyBorderlessFullscreen(HWND window)
{
    MONITORINFO monitor_info = {};
    monitor_info.cbSize = sizeof(monitor_info);
    const HMONITOR monitor = MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
    if (!monitor || !GetMonitorInfoW(monitor, &monitor_info)) {
        return false;
    }

    LONG_PTR style = GetWindowLongPtrW(window, GWL_STYLE);
    style &= ~(WS_OVERLAPPEDWINDOW | WS_CHILD);
    style |= WS_POPUP | WS_VISIBLE | WS_MAXIMIZE;

    LONG_PTR extended_style = GetWindowLongPtrW(window, GWL_EXSTYLE);
    extended_style &= ~(WS_EX_DLGMODALFRAME | WS_EX_CLIENTEDGE | WS_EX_STATICEDGE | WS_EX_WINDOWEDGE);

    SetLastError(ERROR_SUCCESS);
    const LONG_PTR old_style = SetWindowLongPtrW(window, GWL_STYLE, style);
    if (!old_style && GetLastError() != ERROR_SUCCESS) {
        return false;
    }

    SetLastError(ERROR_SUCCESS);
    const LONG_PTR old_extended_style = SetWindowLongPtrW(window, GWL_EXSTYLE, extended_style);
    if (!old_extended_style && GetLastError() != ERROR_SUCCESS) {
        return false;
    }

    const RECT& bounds = monitor_info.rcMonitor;
    return SetWindowPos(window, HWND_TOP, bounds.left, bounds.top,
                        bounds.right - bounds.left, bounds.bottom - bounds.top,
                        SWP_FRAMECHANGED | SWP_NOOWNERZORDER | SWP_SHOWWINDOW) != FALSE;
}

DWORD WINAPI BorderlessWorker(void* parameter)
{
    const HWND window = reinterpret_cast<HWND>(parameter);

    // LET IT DIE reapplies its framed window settings shortly after CreateDevice.
    // Wait for that initialization, then keep correcting the window until it has
    // remained natively borderless for two seconds.
    Sleep(6000);

    DWORD stable_milliseconds = 0;
    DWORD attempts = 0;
    constexpr DWORD interval_milliseconds = 50;
    constexpr DWORD maximum_runtime_milliseconds = 60000;

    for (DWORD elapsed = 0; elapsed < maximum_runtime_milliseconds && IsWindow(window);
         elapsed += interval_milliseconds) {
        if (!IsBorderlessFullscreen(window)) {
            stable_milliseconds = 0;
            if (ApplyBorderlessFullscreen(window)) {
                ++attempts;
            }
        } else {
            stable_milliseconds += interval_milliseconds;
            if (stable_milliseconds >= 2000) {
                Log("Delayed borderless pass completed after %lu correction(s).",
                    static_cast<unsigned long>(attempts));
                return 0;
            }
        }
        Sleep(interval_milliseconds);
    }

    Log("Delayed borderless pass ended after %lu correction(s); final state=%s.",
        static_cast<unsigned long>(attempts),
        IsBorderlessFullscreen(window) ? "borderless" : "not borderless");
    return 0;
}

void StartBorderlessWorker(HWND window)
{
    if (!window || InterlockedCompareExchange(&g_borderless_worker_started, 1, 0) != 0) {
        return;
    }

    const HANDLE worker = CreateThread(nullptr, 0, BorderlessWorker,
                                       reinterpret_cast<void*>(window), 0, nullptr);
    if (worker) {
        CloseHandle(worker);
    } else {
        InterlockedExchange(&g_borderless_worker_started, 0);
        Log("Could not start delayed borderless pass (error %lu).",
            static_cast<unsigned long>(GetLastError()));
    }
}

HRESULT STDMETHODCALLTYPE BorderlessReset(IDirect3DDevice9* device, D3DPRESENT_PARAMETERS* parameters)
{
    if (!g_original_reset || !parameters) {
        return D3DERR_INVALIDCALL;
    }

    D3DPRESENT_PARAMETERS adjusted = *parameters;
    const BOOL original_windowed = adjusted.Windowed;
    const UINT original_width = adjusted.BackBufferWidth;
    const UINT original_height = adjusted.BackBufferHeight;

    D3DDEVICE_CREATION_PARAMETERS creation = {};
    HWND window = adjusted.hDeviceWindow;
    if (!window && SUCCEEDED(device->GetCreationParameters(&creation))) {
        window = creation.hFocusWindow;
    }

    if (!original_windowed) {
        MONITORINFO monitor_info = {};
        monitor_info.cbSize = sizeof(monitor_info);
        const HMONITOR monitor = MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
        if (monitor && GetMonitorInfoW(monitor, &monitor_info)) {
            adjusted.Windowed = TRUE;
            adjusted.hDeviceWindow = window;
            adjusted.BackBufferWidth = static_cast<UINT>(monitor_info.rcMonitor.right - monitor_info.rcMonitor.left);
            adjusted.BackBufferHeight = static_cast<UINT>(monitor_info.rcMonitor.bottom - monitor_info.rcMonitor.top);
            adjusted.BackBufferFormat = D3DFMT_UNKNOWN;
            adjusted.FullScreen_RefreshRateInHz = 0;

            Log("Reset: original=%ux%u windowed=0; adjusted=%ux%u windowed=1.",
                original_width, original_height, adjusted.BackBufferWidth, adjusted.BackBufferHeight);
        }
    } else {
        Log("Reset: passing through %ux%u windowed=1.", original_width, original_height);
    }

    const HRESULT result = g_original_reset(device, &adjusted);
    if (SUCCEEDED(result)) {
        *parameters = adjusted;
        if (!original_windowed && window) {
            ApplyBorderlessFullscreen(window);
        }
        Log("Reset succeeded (HRESULT 0x%08lX).", static_cast<unsigned long>(result));
    } else {
        Log("Reset failed (HRESULT 0x%08lX).", static_cast<unsigned long>(result));
    }
    return result;
}

bool HookDeviceReset(IDirect3DDevice9* device)
{
    if (!device) {
        return false;
    }

    void*** object = reinterpret_cast<void***>(device);
    void** vtable = *object;
    constexpr size_t reset_index = 16;

    if (vtable[reset_index] == reinterpret_cast<void*>(&BorderlessReset)) {
        return true;
    }

    DWORD old_protection = 0;
    if (!VirtualProtect(&vtable[reset_index], sizeof(void*), PAGE_EXECUTE_READWRITE, &old_protection)) {
        Log("Could not make the Direct3D Reset entry writable (error %lu).",
            static_cast<unsigned long>(GetLastError()));
        return false;
    }

    g_original_reset = reinterpret_cast<ResetFunction>(vtable[reset_index]);
    InterlockedExchangePointer(reinterpret_cast<void* volatile*>(&vtable[reset_index]),
                               reinterpret_cast<void*>(&BorderlessReset));
    FlushInstructionCache(GetCurrentProcess(), &vtable[reset_index], sizeof(void*));

    DWORD ignored = 0;
    VirtualProtect(&vtable[reset_index], sizeof(void*), old_protection, &ignored);
    Log("Installed Direct3D Reset hook for native-resolution borderless mode.");
    return true;
}

class Direct3D9Proxy final : public IDirect3D9 {
public:
    explicit Direct3D9Proxy(IDirect3D9* real) : real_(real) {}

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** object) override
    {
        if (!object) {
            return E_POINTER;
        }
        if (riid == __uuidof(IUnknown) || riid == __uuidof(IDirect3D9)) {
            *object = static_cast<IDirect3D9*>(this);
            AddRef();
            return S_OK;
        }
        return real_->QueryInterface(riid, object);
    }

    ULONG STDMETHODCALLTYPE AddRef() override { return real_->AddRef(); }

    ULONG STDMETHODCALLTYPE Release() override
    {
        const ULONG remaining = real_->Release();
        if (!remaining) {
            delete this;
        }
        return remaining;
    }

    HRESULT STDMETHODCALLTYPE RegisterSoftwareDevice(void* initialize_function) override
    {
        return real_->RegisterSoftwareDevice(initialize_function);
    }

    UINT STDMETHODCALLTYPE GetAdapterCount() override { return real_->GetAdapterCount(); }

    HRESULT STDMETHODCALLTYPE GetAdapterIdentifier(UINT adapter, DWORD flags, D3DADAPTER_IDENTIFIER9* identifier) override
    {
        return real_->GetAdapterIdentifier(adapter, flags, identifier);
    }

    UINT STDMETHODCALLTYPE GetAdapterModeCount(UINT adapter, D3DFORMAT format) override
    {
        return real_->GetAdapterModeCount(adapter, format);
    }

    HRESULT STDMETHODCALLTYPE EnumAdapterModes(UINT adapter, D3DFORMAT format, UINT mode,
                                               D3DDISPLAYMODE* display_mode) override
    {
        return real_->EnumAdapterModes(adapter, format, mode, display_mode);
    }

    HRESULT STDMETHODCALLTYPE GetAdapterDisplayMode(UINT adapter, D3DDISPLAYMODE* mode) override
    {
        return real_->GetAdapterDisplayMode(adapter, mode);
    }

    HRESULT STDMETHODCALLTYPE CheckDeviceType(UINT adapter, D3DDEVTYPE device_type, D3DFORMAT adapter_format,
                                              D3DFORMAT back_buffer_format, BOOL windowed) override
    {
        return real_->CheckDeviceType(adapter, device_type, adapter_format, back_buffer_format, windowed);
    }

    HRESULT STDMETHODCALLTYPE CheckDeviceFormat(UINT adapter, D3DDEVTYPE device_type, D3DFORMAT adapter_format,
                                                DWORD usage, D3DRESOURCETYPE resource_type,
                                                D3DFORMAT check_format) override
    {
        return real_->CheckDeviceFormat(adapter, device_type, adapter_format, usage, resource_type, check_format);
    }

    HRESULT STDMETHODCALLTYPE CheckDeviceMultiSampleType(UINT adapter, D3DDEVTYPE device_type,
                                                         D3DFORMAT surface_format, BOOL windowed,
                                                         D3DMULTISAMPLE_TYPE multi_sample_type,
                                                         DWORD* quality_levels) override
    {
        return real_->CheckDeviceMultiSampleType(adapter, device_type, surface_format, windowed,
                                                 multi_sample_type, quality_levels);
    }

    HRESULT STDMETHODCALLTYPE CheckDepthStencilMatch(UINT adapter, D3DDEVTYPE device_type,
                                                     D3DFORMAT adapter_format, D3DFORMAT render_target_format,
                                                     D3DFORMAT depth_stencil_format) override
    {
        return real_->CheckDepthStencilMatch(adapter, device_type, adapter_format, render_target_format,
                                             depth_stencil_format);
    }

    HRESULT STDMETHODCALLTYPE CheckDeviceFormatConversion(UINT adapter, D3DDEVTYPE device_type,
                                                          D3DFORMAT source_format,
                                                          D3DFORMAT target_format) override
    {
        return real_->CheckDeviceFormatConversion(adapter, device_type, source_format, target_format);
    }

    HRESULT STDMETHODCALLTYPE GetDeviceCaps(UINT adapter, D3DDEVTYPE device_type, D3DCAPS9* caps) override
    {
        return real_->GetDeviceCaps(adapter, device_type, caps);
    }

    HMONITOR STDMETHODCALLTYPE GetAdapterMonitor(UINT adapter) override
    {
        return real_->GetAdapterMonitor(adapter);
    }

    HRESULT STDMETHODCALLTYPE CreateDevice(UINT adapter, D3DDEVTYPE device_type, HWND focus_window,
                                           DWORD behavior_flags, D3DPRESENT_PARAMETERS* parameters,
                                           IDirect3DDevice9** device) override
    {
        if (!parameters || !device) {
            return D3DERR_INVALIDCALL;
        }

        HWND window = parameters->hDeviceWindow ? parameters->hDeviceWindow : focus_window;
        if (!window) {
            window = GetForegroundWindow();
        }

        MONITORINFO monitor_info = {};
        monitor_info.cbSize = sizeof(monitor_info);
        const HMONITOR monitor = MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
        if (!monitor || !GetMonitorInfoW(monitor, &monitor_info)) {
            Log("Unable to determine monitor; passing original presentation parameters through.");
            return real_->CreateDevice(adapter, device_type, focus_window, behavior_flags, parameters, device);
        }

        D3DPRESENT_PARAMETERS adjusted = *parameters;
        const UINT original_width = adjusted.BackBufferWidth;
        const UINT original_height = adjusted.BackBufferHeight;
        const BOOL original_windowed = adjusted.Windowed;

        adjusted.Windowed = TRUE;
        adjusted.hDeviceWindow = window;
        adjusted.BackBufferWidth = static_cast<UINT>(monitor_info.rcMonitor.right - monitor_info.rcMonitor.left);
        adjusted.BackBufferHeight = static_cast<UINT>(monitor_info.rcMonitor.bottom - monitor_info.rcMonitor.top);
        adjusted.BackBufferFormat = D3DFMT_UNKNOWN;
        adjusted.FullScreen_RefreshRateInHz = 0;

        if (window) {
            SetWindowLongPtrW(window, GWL_STYLE, WS_POPUP | WS_VISIBLE);
            SetWindowLongPtrW(window, GWL_EXSTYLE,
                              GetWindowLongPtrW(window, GWL_EXSTYLE) &
                                  ~(WS_EX_WINDOWEDGE | WS_EX_CLIENTEDGE | WS_EX_DLGMODALFRAME | WS_EX_STATICEDGE));
            SetWindowPos(window, HWND_TOP, monitor_info.rcMonitor.left, monitor_info.rcMonitor.top,
                         static_cast<int>(adjusted.BackBufferWidth), static_cast<int>(adjusted.BackBufferHeight),
                         SWP_FRAMECHANGED | SWP_SHOWWINDOW | SWP_NOACTIVATE);
        }

        Log("CreateDevice: original=%ux%u windowed=%d; adjusted=%ux%u windowed=1 at (%ld,%ld).",
            original_width, original_height, original_windowed, adjusted.BackBufferWidth,
            adjusted.BackBufferHeight, monitor_info.rcMonitor.left, monitor_info.rcMonitor.top);

        const HRESULT result = real_->CreateDevice(adapter, device_type, focus_window, behavior_flags,
                                                   &adjusted, device);

        if (SUCCEEDED(result)) {
            *parameters = adjusted;
            if (window) {
                SetWindowPos(window, HWND_TOP, monitor_info.rcMonitor.left, monitor_info.rcMonitor.top,
                             static_cast<int>(adjusted.BackBufferWidth), static_cast<int>(adjusted.BackBufferHeight),
                             SWP_FRAMECHANGED | SWP_SHOWWINDOW | SWP_NOACTIVATE);
            }
            HookDeviceReset(*device);
            Log("CreateDevice succeeded (HRESULT 0x%08lX).", static_cast<unsigned long>(result));
            StartBorderlessWorker(window);
        } else {
            Log("CreateDevice failed (HRESULT 0x%08lX).", static_cast<unsigned long>(result));
        }

        return result;
    }

private:
    IDirect3D9* real_;
};

} // namespace

IDirect3D9* WINAPI Direct3DCreate9(UINT sdk_version)
{
    using Function = IDirect3D9* (WINAPI*)(UINT);
    const auto real_create = RealProc<Function>("Direct3DCreate9");
    if (!real_create) {
        return nullptr;
    }

    IDirect3D9* real = real_create(sdk_version);
    if (!real) {
        return nullptr;
    }

    Log("Loaded native borderless wrapper version %s.", kModVersion);
    return new Direct3D9Proxy(real);
}

HRESULT WINAPI Direct3DCreate9Ex(UINT sdk_version, IDirect3D9Ex** d3d9ex)
{
    using Function = HRESULT (WINAPI*)(UINT, IDirect3D9Ex**);
    const auto real_create = RealProc<Function>("Direct3DCreate9Ex");
    if (!real_create) {
        return HRESULT_FROM_WIN32(ERROR_PROC_NOT_FOUND);
    }

    // Forward the 9Ex interface unchanged until its device path is handled.
    const HRESULT result = real_create(sdk_version, d3d9ex);
    Log("Direct3DCreate9Ex forwarded (HRESULT 0x%08lX).", static_cast<unsigned long>(result));
    return result;
}

int WINAPI D3DPERF_BeginEvent(D3DCOLOR color, LPCWSTR name)
{
    using Function = int (WINAPI*)(D3DCOLOR, LPCWSTR);
    const auto function = RealProc<Function>("D3DPERF_BeginEvent");
    return function ? function(color, name) : -1;
}

int WINAPI D3DPERF_EndEvent()
{
    using Function = int (WINAPI*)();
    const auto function = RealProc<Function>("D3DPERF_EndEvent");
    return function ? function() : -1;
}

void WINAPI D3DPERF_SetOptions(DWORD options)
{
    using Function = void (WINAPI*)(DWORD);
    const auto function = RealProc<Function>("D3DPERF_SetOptions");
    if (function) {
        function(options);
    }
}

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID)
{
    if (reason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(instance);
    }
    return TRUE;
}
