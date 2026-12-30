// SPDX-License-Identifier: GPL-3.0-or-later
// What the test program (main.cpp) and a game (game_main.cpp) share: the log file, the crash report and the start of ReXGlue.
#pragma once
#include <atomic>
#include <chrono>
#include <csignal>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <strings.h>
#include <filesystem>
#include <memory>
#include <mutex>
#include <set>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

#include <fcntl.h>
#include <pthread.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#include <rex/app/title_app.h>
#include <rex/chrono.h>
#include <rex/filesystem/cache_file.h>
#include <rex/kernel/title_runtime.h>
#include <rex/logging/logger.h>
#include <rex/memory/virtual_memory.h>
#include <rex/module.h>
#include <rex/platform/exception_handler.h>
#include <rex/platform/thread.h>
#include <rex/string/text.h>
#include <rex/ui/ui_system.h>
#include <rex/xam/content_manager.h>

#include "crash_report.h"
#include "save_copies.h"
#include "saved_data_place.h"
#include "update.h"

#include GAME_INIT_HEADER
#if __has_include("app_title.h")
#include "app_title.h"  // from ../build.sh
#else
#define APP_TITLE GAME_NAME
#endif
#ifndef APP_VERSION
#define APP_VERSION "unknown"
#endif

#ifdef __PROSPERO__
// The program is an installed app. It sees its own folder as /app0, and the system keeps /download0 for it.
#define DATA_FOLDER "/download0"
#define NAMES_FILE update_names_file  // of the installed program or of the update that runs
#define COPIES_FOLDER "/data/xrecomp360/saves"  // stays when the app is deleted, see save_copies.h
extern "C" int sceKernelSendNotificationRequest(uint32_t device, void* request, size_t size, int wait);
extern "C" int sceSystemServiceHideSplashScreen();
extern "C" int sceKernelAvailableFlexibleMemorySize(size_t* size);
extern "C" void ps5_count_stacks(unsigned* ours, unsigned* refused);  // ../../graphics/src/threads_ps5.c
extern "C" uint64_t ps5_mapped_memory();  // ../../graphics/src/app_ps5.c
extern "C" uint64_t radv_ps5_memory_available_bytes();  // these two are in the graphics driver
extern "C" uint64_t radv_ps5_allocated_bytes;
extern "C" size_t sceKernelGetDirectMemorySize();
extern "C" int sceKernelAvailableDirectMemorySize(int64_t first, int64_t end, size_t alignment, int64_t* physical, size_t* size);
#else
#define DATA_FOLDER "/tmp/recompforge/rexglue"
#define COPIES_FOLDER "/tmp/recompforge-saves"
#endif

// REX_DECLARE_MODULE's function, once per module, renamed by CMakeLists.txt.
#define MODULE(id) extern "C" rex::IInterface* ReXCreateInterface_##id(const char*, rex::u32)
MODULE(filesystem);
MODULE(xam);
MODULE(xbdm);
MODULE(kernel);
MODULE(hid);
MODULE(apu);
MODULE(ui);
MODULE(gpu);
MODULE(gpu_null);
MODULE(gpu_vulkan);
rex::IModule& ConsoleDriverModule();

namespace {

using namespace std::chrono_literals;

FILE* log_file;

void Say(const char* format, ...) {
  char line[600];
  va_list list;
  va_start(list, format);
  std::vsnprintf(line, sizeof line, format, list);
  va_end(list);
#ifndef __PROSPERO__  // nobody sees the text of an installed app, so it only goes to the log file
  std::printf("%s\n", line);
  std::fflush(stdout);
#endif
  if (log_file) {
    std::fprintf(log_file, "%s\n", line);
    std::fflush(log_file);
  }
}

/// Which of the two programs this is: the one in the .pkg, or a newer one from the console's storage.
[[maybe_unused]] std::string WhichProgram() {
  return update_report.result == kUpdateRuns ? "update " + std::to_string(update_build) : "installed program";
}

/// Shows a message in the corner of the console's screen.
std::atomic<int64_t> last_message_ms = 0;
int64_t NowMs() { return std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
void Notify([[maybe_unused]] const char* text) {
  last_message_ms = NowMs();
#ifdef __PROSPERO__
  static struct {
    uint8_t unknown[45];
    char message[3075];
  } request;
  std::snprintf(request.message, sizeof request.message, "XRecomp360 %s: %s", GAME_NAME, text);
  sceKernelSendNotificationRequest(0, &request, sizeof request, 0);
#endif
}

// ---- If something goes wrong

[[maybe_unused]] char last_words[200];  // the message with which ReXGlue gave up, if it did

#ifdef __PROSPERO__
extern "C" int sceSystemServiceLoadExec(const char* path, const char* const* arguments);
#endif

/// The last step of main. Returning from it is refused with signal 12 on the console, which looked like a crash after everything was done.
/// Homebrew asks the system to close the app instead. If that does nothing, the program ends without a message.
void CloseApp() {
  if (log_file) std::fclose(log_file);
  log_file = nullptr;
#ifdef __PROSPERO__
  std::fflush(nullptr);
  for (int number : {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGSYS, SIGTRAP}) signal(number, SIG_DFL);
  int (*volatile close_app)(const char*, const char* const*) = sceSystemServiceLoadExec;  // 0 if the console does not have it
  if (close_app && close_app("exit", nullptr) == 0) std::this_thread::sleep_for(5s);
  EndNow();
#endif
}

#ifdef __PROSPERO__
extern "C" __attribute__((visibility("hidden"))) unsigned char __image_start[], __text_end[];
#endif

/// ReXGlue sets a handler of its own when it starts, which writes what the exception says. So this is called again after that.
void WatchForExceptions() {
  std::set_terminate([] {
    char text[300];
    DescribeException(text, sizeof text);
    Say("%s", text);
#ifdef __PROSPERO__
    WriteCalls();
#endif
    __builtin_trap();
  });
}

void WatchForCrashes() {
#ifdef __PROSPERO__
  crash_setup.start = reinterpret_cast<uintptr_t>(__image_start), crash_setup.end = reinterpret_cast<uintptr_t>(__text_end);
  crash_setup.names_file = NAMES_FILE;
  crash_setup.log = [] { return log_file ? fileno(log_file) : -1; };
  crash_setup.notify = Notify;
  crash_setup.last_words = last_words;
  struct sigaction action{};
  action.sa_sigaction = OnCrash;
  action.sa_flags = SA_SIGINFO | SA_ONSTACK;
  sigemptyset(&action.sa_mask);
  for (int number : {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGSYS, SIGTRAP}) sigaction(number, &action, nullptr);
#endif
  WatchForExceptions();
}

}  // namespace

#ifdef __PROSPERO__
/// ../build.sh links every call of abort to this one. The signal that follows comes from inside the system, where its handler cannot see the callers.
extern "C" [[noreturn]] void __real_abort();
extern "C" [[noreturn]] void __wrap_abort() {
  static std::atomic<bool> is_described = false;
  if (!is_described.exchange(true)) WriteCalls();
  __real_abort();
}
#endif

namespace {

rex::IModule* Get(rex::CreateInterfaceFn create) {
  return static_cast<rex::IModule*>(create(rex::IModule::kInterface.name, rex::IModule::kInterface.version));
}

std::atomic<int> exit_reason = -1;  // set when the program ends
std::filesystem::path program_folder;  // holds the folder game, disc2 and so on when the game has more discs, and addons when it has add-ons

std::mutex screen_lock;
rex::ui::IUISystem* screen = nullptr;  // while a game runs. Whoever uses it holds the lock

class RecompiledApp : public rex::app::TitleApp {
 public:
  RecompiledApp() : TitleApp(GAME_NAME, GetRecompiledModule()) {}

  void OnRegisterCoreModules(std::vector<rex::IModule*>& modules) override {
    modules = {Get(ReXCreateInterface_filesystem), Get(ReXCreateInterface_xam), Get(ReXCreateInterface_xbdm), Get(ReXCreateInterface_kernel)};
  }
  void OnModules(std::vector<std::string>& modules) override { modules.clear(); }  // nothing is loaded by name
  void OnRegisterModules(std::vector<rex::IModule*>& modules) override {
    WatchForExceptions();
    TitleApp::OnRegisterModules(modules);
    for (rex::CreateInterfaceFn create : {ReXCreateInterface_hid, ReXCreateInterface_apu, ReXCreateInterface_ui, ReXCreateInterface_gpu, ReXCreateInterface_gpu_null, ReXCreateInterface_gpu_vulkan}) {
      modules.push_back(Get(create));
    }
    modules.push_back(&ConsoleDriverModule());
  }
  rex::Result<void> OnTitleLaunch(rex::kernel::TitleRuntime& title) override {
    WatchForExceptions();
    if (auto base = TitleApp::OnTitleLaunch(title); !base) return base;
    AddContent(title);
    std::lock_guard guard(screen_lock);
    screen = REX_UI();
    return rex::Ok();
  }
  void OnTitleUnload(rex::kernel::TitleRuntime& title) override {
    {
      std::lock_guard guard(screen_lock);
      screen = nullptr;
    }
    TitleApp::OnTitleUnload(title);
  }
  void OnTitleExit(rex::kernel::TitleExitReason reason) override {
    if (reason == rex::kernel::TitleExitReason::kNewLaunch) return TitleApp::OnTitleExit(reason);  // a disc with several games: starts again
    exit_reason = static_cast<int>(reason);
    rex::app::RequestShutdown(0);
  }

 private:
  static std::filesystem::path Child(const std::filesystem::path& folder, const char* wanted) {
    std::error_code error;
    for (const auto& entry : std::filesystem::directory_iterator(folder, error)) {
      if (strcasecmp(entry.path().filename().c_str(), wanted) == 0) return entry.path();
    }
    return {};
  }

  /// Some discs hold extra content that the game would copy to the hard drive, which can be larger than the console's space for
  /// saves. It is registered at its place on the disc instead, so that the game finds it installed. The add-ons that the app put into
  /// the folder addons get the same, as they are: the name of the file is the name under which a game asks for one again.
  void AddContent(rex::kernel::TitleRuntime& title) {
    std::error_code error;
    auto& content = title.GetContentManager();
    std::set<std::string> added;
    const auto add = [&](const std::filesystem::path& file, const char* kind) {
      std::error_code ignored;
      if (!file.filename().string().starts_with(".") && std::filesystem::is_regular_file(file, ignored)) {
        const auto one = content.InstallContent(file, {.require_running_title = false, .extract = false});
        if (one) Say("%s is used from there: %s", kind, file.filename().c_str()), added.insert(one->GetFileName());
        else Say("%s is left out: %s, %s", kind, file.filename().c_str(), one.error().message.c_str());
      }
    };
    std::vector<std::filesystem::path> discs = {program_folder / "game"};
    for (int disc = 1; disc <= 9; ++disc) discs.push_back(program_folder / ("disc" + std::to_string(disc)));
    for (const auto& disc : discs) {
      const auto shared = Child(Child(disc, "Content"), "0000000000000000");
      if (shared.empty()) continue;
      for (const auto& owner : std::filesystem::directory_iterator(shared, error)) {
        const auto packages = owner.path() / "00000002";  // content for a game, not an update of the console
        for (const auto& file : std::filesystem::directory_iterator(packages, error)) add(file.path(), "Content on the disc");
      }
    }
    for (const auto& file : std::filesystem::directory_iterator(program_folder / "addons", error)) add(file.path(), "An add-on");
    // An earlier package of this game can have had more of them. Their entries lie with the saves, and the game would find one that does not open.
    for (const auto& old : content.ListInstalledPackages(rex::kernel::kRunningTitleID)) {
      if (!old.in_place || added.contains(old.data.GetFileName())) continue;
      const bool gone = bool(content.DeleteContent(0, old.data));
      Say("An add-on is no longer in the package%s: %s", gone ? "" : ", but its entry stays", old.data.GetFileName().c_str());
    }
  }
};

int RunTitle(const rex::CLIArgList& args) {
  RecompiledApp app;
  if (app.Init(args) && app.LaunchTitle()) {
    app.Run();
  }
  return app.Shutdown();
}

std::filesystem::path FindProgramFolder(const char* argument) {
  std::error_code error;
  std::vector<std::filesystem::path> places;
  if (argument && *argument) places.push_back(std::filesystem::path(argument).parent_path());
#ifdef __PROSPERO__
  places.push_back("/app0");
#else
  places.push_back(std::filesystem::current_path(error));
#endif
  for (const auto& place : places) {
    // A disc can write the name as Default.xex. ReXGlue finds a game's files in any case, but this folder is read directly.
    if (place.empty() || !std::filesystem::is_directory(place / "game", error)) continue;
    for (const auto& entry : std::filesystem::directory_iterator(place / "game", error)) {
      if (strcasecmp(entry.path().filename().c_str(), "default.xex") == 0) return place;
    }
  }
  return {};
}


/// The title id of the game in this folder, or 0.
[[maybe_unused]] uint32_t FindTitleId(const std::filesystem::path& folder) {
  std::error_code error;
  for (const auto& entry : std::filesystem::directory_iterator(folder / "game", error)) {
    if (strcasecmp(entry.path().filename().c_str(), "default.xex") == 0) return ReadTitleId(entry.path());
  }
  return 0;
}

/// The places for copies of the saves. In /data they lie under the title id of the Xbox 360 game and then under the app id, so that a game
/// finds its saves when it was made again with another app id, and two games never share a folder.
[[maybe_unused]] SaveCopies MakeSaveCopies(const std::filesystem::path& folder, const SaveReport& report) {
  namespace fs = std::filesystem;
  const fs::path all = COPIES_FOLDER, own = APP_ID;
  std::error_code error;
  const uint32_t title = FindTitleId(folder);
  fs::path place = all / own;
  std::vector<fs::path> older;
  if (title != 0) {
    char name[9];
    std::snprintf(name, sizeof name, "%08X", unsigned(title));
    older.push_back(place);  // where the first version with copies put them
    place = all / name / own;
    for (const auto& entry : fs::directory_iterator(all / name, error)) {
      if (entry.path().filename() != own) older.push_back(entry.path());
    }
  }
  report("Saves: this is title " + (title ? place.parent_path().filename().string() : std::string("unknown")) + ", other installations: " + std::to_string(older.size() - (title != 0)));
  return SaveCopies(DATA_FOLDER, {std::make_shared<SavedDataPlace>(APP_TITLE, report), std::make_shared<FolderPlace>(place, report)}, older, report);
}

/// Runs ReXGlue with the console's drivers until the program ends. more_words are settings such as --runtime.protect_zero=false.
int RunReXGlue(const std::filesystem::path& folder, const char* log_level, const std::vector<std::string>& more_words = {}) {
  program_folder = folder;
  setenv("REX_EXECUTABLE", (folder / "eboot.elf").c_str(), 1);
  setenv("HOME", DATA_FOLDER, 1);
  setenv("XDG_RUNTIME_DIR", DATA_FOLDER, 1);
  std::vector<std::string> words = {(folder / "eboot.elf").string(), "--game_data_root=" + (folder / "game").string(), "--app.root=" DATA_FOLDER,
                                    "--ui.driver=console", "--apu.driver=console", "--hid.drivers=console", "--gpu.driver=vulkan", std::string("--log.level=") + log_level};
#ifndef __PROSPERO__
  if (const char* driver = std::getenv("GPU_DRIVER")) words.push_back(std::string("--gpu.driver=") + driver);
#endif
  words.insert(words.end(), more_words.begin(), more_words.end());
  std::vector<char*> pointers;
  for (std::string& word : words) pointers.push_back(word.data());
  pointers.push_back(nullptr);
  try {
    return rex::app::detail::RunEntry(RunTitle, rex::CLIArgList::Parse(static_cast<int>(words.size()), pointers.data()));
  } catch (...) {
    char text[300];
    DescribeException(text, sizeof text);
    Say("%s", text);
    return 1;
  }
}

/// The log lies next to the program, or in its data folder when that cannot be written.
/// Starts a new log. A game keeps the logs of its last runs, because playing on after a restart must not lose what happened before.
void OpenLog([[maybe_unused]] const char* name) {
#ifdef __PROSPERO__
  for (const std::string folder : {"/app0/", DATA_FOLDER "/"}) {
    const std::string path = folder + name;
#ifdef KEEP_LOGS
    for (int i = KEEP_LOGS; i > 0; --i) {
      std::rename((path + (i > 1 ? "." + std::to_string(i - 1) : "")).c_str(), (path + "." + std::to_string(i)).c_str());
    }
#endif
    log_file = std::fopen(path.c_str(), "w");
    if (!log_file) continue;
    std::fclose(log_file);
    log_file = std::fopen(path.c_str(), "a");  // two writers, each adding at the end
    const int errors = open(path.c_str(), O_WRONLY | O_APPEND);  // ReXGlue reports crashes on stderr
    if (errors >= 0) dup2(errors, 2), dup2(errors, 1);
    break;
  }
  Notify((WhichProgram() + " started, build " BUILD_ID + (log_file ? "" : ", but it cannot write a log")).c_str());
#else
  std::error_code error;
  std::filesystem::create_directories(DATA_FOLDER "/logs", error);
  log_file = std::fopen((std::string(DATA_FOLDER "/") + name).c_str(), "w");
  dup2(1, 2);
#endif
}

void SayMemory() {
#ifdef __PROSPERO__
  size_t own = 0, shared = 0;
  int64_t place = 0;
  sceKernelAvailableFlexibleMemorySize(&own);
  sceKernelAvailableDirectMemorySize(0, int64_t(sceKernelGetDirectMemorySize()), 0x200000, &place, &shared);
  Say("Memory free: %zu MB for the program's own use, %zu MB of the %zu MB to share with graphics, %zu MB of that in one piece", own >> 20,
      size_t(radv_ps5_memory_available_bytes() >> 20), sceKernelGetDirectMemorySize() >> 20, shared >> 20);
  Say("Memory taken: %zu MB by the program, %zu MB by the graphics driver", size_t(ps5_mapped_memory() >> 20), size_t(__atomic_load_n(&radv_ps5_allocated_bytes, __ATOMIC_RELAXED) >> 20));
  unsigned stacks = 0, refused = 0;
  ps5_count_stacks(&stacks, &refused);
  Say("Threads: %u on stacks in shared memory, %u refused there", stacks, refused);
#endif
}

/// The shader compiler of the driver needs a deep stack. Returns when run has ended.
bool RunOnDeepStack(void* (*run)(void*)) {
  pthread_attr_t attributes;
  pthread_attr_init(&attributes);
  pthread_attr_setstacksize(&attributes, size_t{16} << 20);
  pthread_t thread;
  return pthread_create(&thread, &attributes, run, nullptr) == 0 && pthread_join(thread, nullptr) == 0;
}

}  // namespace
