// SPDX-License-Identifier: GPL-3.0-or-later
// XRecomp360.exe: the window of the app on Windows. It starts the app's own program (app\engine\server.py) without a console window and shows its page with
// WebView2, the part of Windows that draws web pages. The program's output says when it is ready, when it works, and when an update has to be installed.
// Its input is only held open: when this window ends in any way, the program notices it and ends too.
#define _WIN32_WINNT 0x0A00
#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include <bcrypt.h>
#include <dwmapi.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>

#include <atomic>
#include <functional>
#include <string>
#include <thread>

// The headers of llvm-mingw leave out the ids of interfaces, which Clang understands with -fms-extensions.
#undef __uuidof
#undef MIDL_INTERFACE
#define MIDL_INTERFACE(id) struct __declspec(uuid(id)) __declspec(novtable)
#include "WebView2.h"

namespace {

constexpr wchar_t kName[] = L"XRecomp360";
constexpr wchar_t kClass[] = L"XRecomp360.Window";
constexpr UINT kReady = WM_APP + 1, kBusy = WM_APP + 2, kInstall = WM_APP + 3, kEnded = WM_APP + 4, kClose = WM_APP + 5;
constexpr UINT_PTR kNoAnswer = 1;

HWND window;
HANDLE program, program_input, mutex;
std::wstring folder, home, address, installer;
ICoreWebView2Controller* controller;
bool busy, in_browser, ending, asking;

std::wstring Wide(const std::string& text) {
  std::wstring result(MultiByteToWideChar(CP_UTF8, 0, text.data(), int(text.size()), nullptr, 0), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), int(text.size()), result.data(), int(result.size()));
  return result;
}

void Problem(const std::wstring& text) { MessageBoxW(window, text.c_str(), kName, MB_OK | MB_ICONERROR); }

/// A function as one of the objects that WebView2 calls back.
template <typename Interface, typename First, typename Second>
class Callback final : public Interface {
 public:
  explicit Callback(std::function<void(First, Second)> action) : action_(std::move(action)) {}
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** result) override {
    if (id != __uuidof(Interface) && id != IID_IUnknown) return *result = nullptr, E_NOINTERFACE;
    AddRef();
    *result = this;
    return S_OK;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++count_; }
  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG left = --count_;
    if (!left) delete this;
    return left;
  }
  HRESULT STDMETHODCALLTYPE Invoke(First first, Second second) override { return action_(first, second), S_OK; }

 private:
  std::function<void(First, Second)> action_;
  std::atomic<ULONG> count_{0};
};

bool IsDark() {
  DWORD light = 1, size = sizeof(light);
  RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &size);
  return !light;
}

void ColorTitle() {
  const BOOL dark = IsDark();
  DwmSetWindowAttribute(window, 20, &dark, sizeof(dark));  // DWMWA_USE_IMMERSIVE_DARK_MODE
}

void OpenLink(const std::wstring& link) {
  if (link.starts_with(L"https://") || link.starts_with(L"http://127.0.0.1:")) ShellExecuteW(window, L"open", link.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
}

void Fit() {
  RECT area;
  GetClientRect(window, &area);
  if (controller) controller->put_Bounds(area);
}

void AskPlainly() {
  asking = false;
  KillTimer(window, kNoAnswer);
  if (MessageBoxW(window, L"XRecomp360 is still working. Close it anyway?\n\nYou can go on later with Continue.", kName, MB_YESNO | MB_ICONQUESTION | MB_DEFBUTTON2) == IDYES) DestroyWindow(window);
}

/// The page asks in its own look. When it does not say that it does, or when someone closes the window again meanwhile, Windows asks, so the window can always be closed.
void AskToClose() {
  ICoreWebView2* page = nullptr;
  if (asking || in_browser || !controller || FAILED(controller->get_CoreWebView2(&page)) || !page) return AskPlainly();
  asking = true;
  SetTimer(window, kNoAnswer, 2000, nullptr);
  const HRESULT sent = page->ExecuteScript(L"window.askToClose ? window.askToClose() : false", new Callback<ICoreWebView2ExecuteScriptCompletedHandler, HRESULT, LPCWSTR>([](HRESULT code, LPCWSTR answer) {
    if (!asking || ending) return;
    if (SUCCEEDED(code) && answer && std::wstring(answer) == L"true") KillTimer(window, kNoAnswer);
    else AskPlainly();
  }));
  page->Release();
  if (FAILED(sent)) AskPlainly();
}

/// Windows 11 always has WebView2, but it can be damaged or removed. Then the page opens in the browser, and this window only ends the app.
void ShowInBrowser() {
  if (in_browser) return;
  in_browser = true;
  InvalidateRect(window, nullptr, TRUE);
  OpenLink(address);
}

void SetUpPage(ICoreWebView2* page) {
  ICoreWebView2Settings* settings = nullptr;
  if (SUCCEEDED(page->get_Settings(&settings)) && settings) {
    settings->put_AreDevToolsEnabled(FALSE);
    settings->put_IsStatusBarEnabled(FALSE);
    ICoreWebView2Settings3* more = nullptr;
    if (SUCCEEDED(settings->QueryInterface(__uuidof(ICoreWebView2Settings3), reinterpret_cast<void**>(&more)))) {
      more->put_AreBrowserAcceleratorKeysEnabled(FALSE);  // no F5 or Ctrl+P, but copying works
      more->Release();
    }
    settings->Release();
  }
  EventRegistrationToken token;
  page->add_NewWindowRequested(new Callback<ICoreWebView2NewWindowRequestedEventHandler, ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs*>([](auto, auto what) {
    LPWSTR link = nullptr;
    what->put_Handled(TRUE);
    if (SUCCEEDED(what->get_Uri(&link)) && link) OpenLink(link), CoTaskMemFree(link);
  }), &token);
  // Only the app's own page is shown here.
  page->add_NavigationStarting(new Callback<ICoreWebView2NavigationStartingEventHandler, ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs*>([](auto, auto what) {
    LPWSTR link = nullptr;
    if (FAILED(what->get_Uri(&link)) || !link) return;
    if (!std::wstring(link).starts_with(address.substr(0, address.find(L'#')))) what->put_Cancel(TRUE);
    CoTaskMemFree(link);
  }), &token);
  page->add_WebMessageReceived(new Callback<ICoreWebView2WebMessageReceivedEventHandler, ICoreWebView2*, ICoreWebView2WebMessageReceivedEventArgs*>([](auto, auto what) {
    LPWSTR text = nullptr;
    if (!asking || FAILED(what->TryGetWebMessageAsString(&text)) || !text) return;
    const bool close = std::wstring(text) == L"close";
    CoTaskMemFree(text);
    asking = false;
    if (close) PostMessageW(window, kClose, 0, 0);  // not from inside a call of the page that this ends
  }), &token);
  page->add_ProcessFailed(new Callback<ICoreWebView2ProcessFailedEventHandler, ICoreWebView2*, ICoreWebView2ProcessFailedEventArgs*>([](auto sender, auto what) {
    COREWEBVIEW2_PROCESS_FAILED_KIND kind;
    if (FAILED(what->get_ProcessFailedKind(&kind))) return;
    if (kind == COREWEBVIEW2_PROCESS_FAILED_KIND_RENDER_PROCESS_EXITED) sender->Reload();
    if (kind == COREWEBVIEW2_PROCESS_FAILED_KIND_BROWSER_PROCESS_EXITED) ShowInBrowser();
  }), &token);
  page->Navigate(address.c_str());
}

void ShowPage() {
  using Create = HRESULT(STDAPICALLTYPE*)(PCWSTR, PCWSTR, ICoreWebView2EnvironmentOptions*, ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler*);
  const HMODULE loader = LoadLibraryExW((folder + L"\\WebView2Loader.dll").c_str(), nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  const auto create = loader ? reinterpret_cast<Create>(reinterpret_cast<void*>(GetProcAddress(loader, "CreateCoreWebView2EnvironmentWithOptions"))) : nullptr;
  if (!create) return ShowInBrowser();
  const HRESULT started = create(nullptr, (home + L"\\window").c_str(), nullptr, new Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler, HRESULT, ICoreWebView2Environment*>([](HRESULT code, auto environment) {
    if (FAILED(code) || !environment) return ShowInBrowser();
    const HRESULT made = environment->CreateCoreWebView2Controller(window, new Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler, HRESULT, ICoreWebView2Controller*>([](HRESULT code, auto made) {
      ICoreWebView2* page = nullptr;
      if (FAILED(code) || !made || FAILED(made->get_CoreWebView2(&page)) || !page) return ShowInBrowser();
      controller = made;
      controller->AddRef();
      ICoreWebView2Controller2* second = nullptr;
      if (SUCCEEDED(controller->QueryInterface(__uuidof(ICoreWebView2Controller2), reinterpret_cast<void**>(&second)))) {
        second->put_DefaultBackgroundColor(IsDark() ? COREWEBVIEW2_COLOR{255, 0x16, 0x18, 0x1c} : COREWEBVIEW2_COLOR{255, 0xf5, 0xf6, 0xf8});
        second->Release();
      }
      SetUpPage(page);
      page->Release();
      Fit();
      controller->MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
    }));
    if (FAILED(made)) ShowInBrowser();
  }));
  if (FAILED(started)) ShowInBrowser();
}

/// Reads the lines of the program until it ends.
void Listen(HANDLE output) {
  std::string text;
  char block[512];
  DWORD size;
  while (ReadFile(output, block, sizeof(block), &size, nullptr) && size) {
    text.append(block, size);
    for (size_t end; (end = text.find('\n')) != std::string::npos; text.erase(0, end + 1)) {
      std::string line = text.substr(0, end);
      if (!line.empty() && line.back() == '\r') line.pop_back();
      if (line.starts_with("ready ")) PostMessageW(window, kReady, atoi(line.c_str() + 6), 0);
      if (line.starts_with("busy ")) PostMessageW(window, kBusy, line[5] == '1', 0);
      if (line.starts_with("install ")) PostMessageW(window, kInstall, 0, reinterpret_cast<LPARAM>(new std::wstring(Wide(line.substr(8)))));
    }
  }
  CloseHandle(output);
  PostMessageW(window, kEnded, 0, 0);
}

std::wstring NewKey() {
  UCHAR bytes[24];
  if (BCryptGenRandom(nullptr, bytes, sizeof(bytes), BCRYPT_USE_SYSTEM_PREFERRED_RNG)) return {};
  std::wstring text;
  for (const UCHAR byte : bytes) text += L"0123456789abcdef"[byte >> 4], text += L"0123456789abcdef"[byte & 15];
  return text;
}

bool StartProgram() {
  const std::wstring python = folder + L"\\app\\python\\python.exe", key = NewKey();
  if (key.empty() || GetFileAttributesW(python.c_str()) == INVALID_FILE_ATTRIBUTES) return false;
  // The key goes through an environment variable, because every program on the PC can see the words of a command.
  SetEnvironmentVariableW(L"XR_KEY", key.c_str());
  SetEnvironmentVariableW(L"XR_WINDOW", std::to_wstring(reinterpret_cast<ULONG_PTR>(window)).c_str());
  address = L"#" + key;
  SECURITY_ATTRIBUTES shared{sizeof(shared), nullptr, TRUE};
  HANDLE input, output, output_end;
  if (!CreatePipe(&input, &program_input, &shared, 0) || !CreatePipe(&output, &output_end, &shared, 0)) return false;
  // The program must not get the ends of this side, or it would never see that they close.
  SetHandleInformation(program_input, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(output, HANDLE_FLAG_INHERIT, 0);
  STARTUPINFOW start{};
  start.cb = sizeof(start);
  start.dwFlags = STARTF_USESTDHANDLES;
  start.hStdInput = input;
  start.hStdOutput = start.hStdError = output_end;
  PROCESS_INFORMATION made{};
  std::wstring command = L"\"" + python + L"\" -X utf8 \"" + folder + L"\\app\\engine\\server.py\" 0 127.0.0.1";
  const BOOL started = CreateProcessW(python.c_str(), command.data(), nullptr, nullptr, TRUE, CREATE_NO_WINDOW, nullptr, home.c_str(), &start, &made);
  CloseHandle(input);
  CloseHandle(output_end);
  if (!started) return CloseHandle(output), false;
  CloseHandle(made.hThread);
  program = made.hProcess;
  AllowSetForegroundWindow(made.dwProcessId);  // for the windows that choose files
  std::thread(Listen, output).detach();
  return true;
}

/// Lets the program put its work away. It gets the time it needs to stop a compiler.
void EndProgram() {
  if (!program) return;
  CloseHandle(program_input);
  if (WaitForSingleObject(program, 15000) == WAIT_TIMEOUT) TerminateProcess(program, 1);
  CloseHandle(program);
  program = nullptr;
}

void SavePlace() {
  WINDOWPLACEMENT place{};
  place.length = sizeof(place);
  if (GetWindowPlacement(window, &place)) RegSetKeyValueW(HKEY_CURRENT_USER, L"Software\\XRecomp360", L"Window", REG_BINARY, &place, sizeof(place));
}

void LoadPlace(int show) {
  WINDOWPLACEMENT place{};
  DWORD size = sizeof(place);
  if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\XRecomp360", L"Window", RRF_RT_REG_BINARY, nullptr, &place, &size) == ERROR_SUCCESS && place.length == sizeof(place) &&
      MonitorFromRect(&place.rcNormalPosition, MONITOR_DEFAULTTONULL)) {
    place.showCmd = place.showCmd == SW_SHOWMAXIMIZED && show != SW_SHOWMINIMIZED ? SW_SHOWMAXIMIZED : show;
    SetWindowPlacement(window, &place);
  } else {
    ShowWindow(window, show);
  }
}

void PaintText(HDC screen, const RECT& area) {
  const bool dark = IsDark();
  const HBRUSH back = CreateSolidBrush(dark ? RGB(0x16, 0x18, 0x1c) : RGB(0xf5, 0xf6, 0xf8));
  FillRect(screen, &area, back);
  DeleteObject(back);
  const int dots = GetDpiForWindow(window);
  const HFONT font = CreateFontW(-MulDiv(12, dots, 72), 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0, L"Segoe UI");
  const HGDIOBJ before = SelectObject(screen, font);
  SetBkMode(screen, TRANSPARENT);
  SetTextColor(screen, dark ? RGB(0xa3, 0xab, 0xb6) : RGB(0x5d, 0x65, 0x70));
  const std::wstring text = in_browser ? L"XRecomp360 is open in your browser, because the part of Windows that shows it here (WebView2) does not work.\n\nKeep this window open. Closing it stops XRecomp360."
                                       : L"XRecomp360 is starting…";
  RECT size = area, place = area;
  InflateRect(&size, -MulDiv(24, dots, 96), 0);
  place = size;
  DrawTextW(screen, text.c_str(), -1, &size, DT_CENTER | DT_WORDBREAK | DT_CALCRECT);
  place.top = (area.bottom - (size.bottom - size.top)) / 2;
  DrawTextW(screen, text.c_str(), -1, &place, DT_CENTER | DT_WORDBREAK);
  SelectObject(screen, before);
  DeleteObject(font);
}

LRESULT CALLBACK Procedure(HWND handle, UINT message, WPARAM first, LPARAM second) {
  switch (message) {
    case kReady:
      address = L"http://127.0.0.1:" + std::to_wstring(first) + L"/" + address;
      ShowPage();
      return 0;
    case kBusy:
      busy = first;
      return 0;
    case kInstall: {
      const auto file = reinterpret_cast<std::wstring*>(second);
      installer = *file;
      delete file;
      DestroyWindow(handle);
      return 0;
    }
    case kEnded:
      if (!ending) {
        ending = true;
        Problem(L"The program of XRecomp360 ended by itself. Open XRecomp360 again. If this happens again, a virus scanner can be the reason.\n\nIts log is " + home + L"\\work\\logs\\server.log");
        DestroyWindow(handle);
      }
      return 0;
    case WM_CLOSE:
      if (busy) AskToClose();
      else DestroyWindow(handle);
      return 0;
    case kClose:
      DestroyWindow(handle);
      return 0;
    case WM_TIMER:
      if (first == kNoAnswer && asking) AskPlainly();
      return 0;
    case WM_ENDSESSION:
      if (first) SavePlace(), EndProgram();
      return 0;
    case WM_DESTROY:
      ending = true;
      SavePlace();
      ShowWindow(handle, SW_HIDE);
      if (controller) controller->Close(), controller->Release(), controller = nullptr;
      PostQuitMessage(0);
      return 0;
    case WM_SIZE:
      Fit();
      if (!controller) InvalidateRect(handle, nullptr, TRUE);
      return 0;
    case WM_MOVE:
      if (controller) controller->NotifyParentWindowPositionChanged();
      return 0;
    case WM_SETFOCUS:
      if (controller) controller->MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
      return 0;
    case WM_SETTINGCHANGE:
      ColorTitle();
      return 0;
    case WM_DPICHANGED: {
      const RECT& area = *reinterpret_cast<const RECT*>(second);
      SetWindowPos(handle, nullptr, area.left, area.top, area.right - area.left, area.bottom - area.top, SWP_NOZORDER | SWP_NOACTIVATE);
      return 0;
    }
    case WM_GETMINMAXINFO: {
      const int dots = GetDpiForWindow(handle);
      reinterpret_cast<MINMAXINFO*>(second)->ptMinTrackSize = {MulDiv(480, dots, 96), MulDiv(400, dots, 96)};
      return 0;
    }
    case WM_ERASEBKGND:
      return 1;
    case WM_PAINT: {
      PAINTSTRUCT paint;
      RECT area;
      const HDC screen = BeginPaint(handle, &paint);
      GetClientRect(handle, &area);
      PaintText(screen, area);
      EndPaint(handle, &paint);
      return 0;
    }
  }
  return DefWindowProcW(handle, message, first, second);
}

}  // namespace

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, PWSTR, int show) {
  SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32);
  SetCurrentProcessExplicitAppUserModelID(L"XRecomp360.App");  // the shortcut has the same one, so both share a place in the taskbar
  // The installer waits until this name is gone.
  mutex = CreateMutexW(nullptr, TRUE, L"Local\\XRecomp360");
  if (GetLastError() == ERROR_ALREADY_EXISTS) {
    const HWND other = FindWindowW(kClass, nullptr);
    if (other) {
      if (IsIconic(other)) ShowWindow(other, SW_RESTORE);
      SetForegroundWindow(other);
    } else {
      Problem(L"XRecomp360 is open already, or it is just closing. If you see no window, wait a moment and open it again.");
    }
    return 0;
  }
  wchar_t path[32768];
  GetModuleFileNameW(nullptr, path, ARRAYSIZE(path));
  folder = path;
  folder.resize(folder.rfind(L'\\'));
  if (GetEnvironmentVariableW(L"LOCALAPPDATA", path, ARRAYSIZE(path)) == 0) return Problem(L"Windows did not say where this app may keep its files."), 1;
  home = std::wstring(path) + L"\\XRecomp360";
  CreateDirectoryW(home.c_str(), nullptr);
  CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  WNDCLASSEXW kind{};
  kind.cbSize = sizeof(kind);
  kind.lpfnWndProc = Procedure;
  kind.hInstance = instance;
  kind.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  kind.hIcon = LoadIconW(instance, MAKEINTRESOURCEW(1));
  kind.hIconSm = static_cast<HICON>(LoadImageW(instance, MAKEINTRESOURCEW(1), IMAGE_ICON, GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), 0));
  kind.lpszClassName = kClass;
  RegisterClassExW(&kind);
  const int dots = GetDpiForSystem();
  window = CreateWindowExW(0, kClass, kName, WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN, CW_USEDEFAULT, CW_USEDEFAULT, MulDiv(1080, dots, 96), MulDiv(760, dots, 96), nullptr, nullptr, instance, nullptr);
  if (!window) return 1;
  ColorTitle();
  LoadPlace(show);
  if (!StartProgram()) {
    ending = true;
    Problem(L"Files of XRecomp360 are missing, or a virus scanner keeps them from starting. Install XRecomp360 again.");
    return 1;
  }
  MSG message;
  while (GetMessageW(&message, nullptr, 0, 0) > 0) {
    TranslateMessage(&message);
    DispatchMessageW(&message);
  }
  EndProgram();
  if (!installer.empty()) {
    // It shows how far it is, waits until this program is gone, and opens the new version.
    const auto result = reinterpret_cast<INT_PTR>(ShellExecuteW(nullptr, L"open", installer.c_str(), L"/SILENT /NORESTART /UPDATE", nullptr, SW_SHOWNORMAL));
    if (result <= 32) window = nullptr, Problem(L"The update could not be started. XRecomp360 stays as it was, open it again.");
  }
  ReleaseMutex(mutex);
  CloseHandle(mutex);
  return 0;
}
