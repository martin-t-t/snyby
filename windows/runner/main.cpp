#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <sddl.h>

#include <cwchar>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

#pragma comment(lib, "advapi32.lib")

namespace {

// The old name: one SnyBy per Windows session.
constexpr wchar_t kSessionMutex[] =
    L"Local\\SnyBy-6F2B8E1C-3D4A-4C5B-9E7F-5A1D2C3B4E60";

// One SnyBy per user, across all their sessions (e.g. the console and a
// Remote Desktop session at once): `Global\SnyBy-<user SID>`. Mutexes may
// be created in the Global namespace without SeCreateGlobalPrivilege (that
// privilege is for file mappings and symbolic links), and the user's SID
// keeps two users of the PC apart. Empty when the SID can't be read.
std::wstring UserMutexName() {
  std::wstring name;
  HANDLE token = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token)) {
    return name;
  }
  DWORD size = 0;
  ::GetTokenInformation(token, TokenUser, nullptr, 0, &size);
  if (size > 0) {
    std::vector<unsigned char> buffer(size);
    if (::GetTokenInformation(token, TokenUser, buffer.data(), size, &size)) {
      auto* user = reinterpret_cast<TOKEN_USER*>(buffer.data());
      wchar_t* sid = nullptr;
      if (::ConvertSidToStringSidW(user->User.Sid, &sid)) {
        name = std::wstring(L"Global\\SnyBy-") + sid;
        ::LocalFree(sid);
      }
    }
  }
  ::CloseHandle(token);
  return name;
}

// Creates the named mutex: true when this process made it (the handle then
// stays open for the process's lifetime), false when it existed (the handle
// is closed, so that the name goes once the other SnyBy quits) or could not
// be opened.
bool CreateFirst(const wchar_t* name, DWORD* error) {
  HANDLE m = ::CreateMutexW(nullptr, TRUE, name);
  *error = ::GetLastError();
  if (m == nullptr) return false;
  if (*error == ERROR_ALREADY_EXISTS) {
    ::CloseHandle(m);
    return false;
  }
  return true;
}

// Takes the single-instance mutex. False when another SnyBy of this user
// holds it.
bool TakeInstanceMutex() {
  const std::wstring user = UserMutexName();
  DWORD error = ERROR_SUCCESS;
  if (!user.empty()) {
    if (CreateFirst(user.c_str(), &error)) return true;
    if (error == ERROR_ALREADY_EXISTS) return false;
    // ERROR_ACCESS_DENIED: the name exists but belongs to someone else (it
    // can't be this user's own SnyBy): fall back to the session name.
  }
  if (CreateFirst(kSessionMutex, &error)) return true;
  // Neither name could be created for another reason: start anyway, as
  // before.
  return error != ERROR_ALREADY_EXISTS && error != ERROR_ACCESS_DENIED;
}

// `--wait-for-pid=<pid>` (Restart and move): the SnyBy that started this one
// is quitting; wait for it (10 s at most) so that it doesn't still hold the
// mutex. Returns whether the flag was there.
bool WaitForParent() {
  int argc = 0;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) return false;
  const wchar_t prefix[] = L"--wait-for-pid=";
  const size_t prefix_length = std::wcslen(prefix);
  bool found = false;
  for (int i = 1; i < argc; i++) {
    if (std::wcsncmp(argv[i], prefix, prefix_length) != 0) continue;
    found = true;
    const DWORD pid =
        static_cast<DWORD>(std::wcstoul(argv[i] + prefix_length, nullptr, 10));
    if (pid != 0) {
      HANDLE parent = ::OpenProcess(SYNCHRONIZE, FALSE, pid);
      if (parent != nullptr) {
        ::WaitForSingleObject(parent, 10000);
        ::CloseHandle(parent);
      }
    }
  }
  ::LocalFree(argv);
  return found;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // One SnyBy at a time. Two would share the library database and the
  // download folders (and fight over them): a second launch, e.g. from the
  // shortcut while SnyBy sits in the tray, shows the first one and quits.
  // After a restart the old SnyBy may still be closing: it is waited for,
  // and the mutex tried again for a few seconds.
  const bool restarted = WaitForParent();
  bool first = TakeInstanceMutex();
  for (int i = 0; !first && restarted && i < 10; i++) {
    ::Sleep(500);
    first = TakeInstanceMutex();
  }
  if (!first) {
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"snyby");
    if (existing != nullptr) {
      ::ShowWindow(existing, ::IsIconic(existing) ? SW_RESTORE : SW_SHOW);
      ::SetForegroundWindow(existing);
    }
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"snyby", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
