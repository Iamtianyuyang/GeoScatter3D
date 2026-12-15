#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <algorithm>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // 将当前 Runner 及其后代放入进程作业。F5 强制停止或热重启退出时，
  // Windows 关闭最后一个作业句柄，确保原生渲染器/预处理器不会成为孤儿。
  // 成功时句柄保留到进程退出，不能提前 CloseHandle（会终止当前 Runner）。
  HANDLE runtime_job = ::CreateJobObjectW(nullptr, nullptr);
  if (runtime_job) {
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!::SetInformationJobObject(runtime_job, JobObjectExtendedLimitInformation,
                                  &limits, sizeof(limits)) ||
        !::AssignProcessToJobObject(runtime_job, ::GetCurrentProcess())) {
      ::CloseHandle(runtime_job);
      ::OutputDebugStringW(L"GeoScatter3D: failed to enable child process cleanup\n");
    }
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

  const bool headless = std::find(command_line_arguments.begin(),
                                  command_line_arguments.end(), "--headless") !=
                        command_line_arguments.end();
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, headless);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"GeoScatter3D", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  // 收到 WM_QUIT 时顶层窗口可能仍然存在。先清空控制器再销毁子窗口，
  // 防止 Flutter 在析构时重入消息回调并访问已释放的引擎。
  window.Destroy();
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
