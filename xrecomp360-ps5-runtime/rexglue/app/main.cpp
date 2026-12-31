// SPDX-License-Identifier: GPL-3.0-or-later
// PS5 RecompForge ReXGlue test: checks the parts of ReXGlue that were changed for the PS5, then runs a small made-up
// Xbox 360 program that was recompiled with ReXGlue 0.16.1. It shows a moving picture through ReXGlue's graphics code and the
// console's Vulkan driver. It also plays tones, reads the pad and reads
// a large file. There is no game data in it.
#include "filesystem/file_system.h"
#include "gpu/xenos/host/picture_counts.h"
#include "gpu/xenos/host/title_picture.h"

#include "console_drivers.h"
#include "shell.h"

namespace {

int passed, failed;

bool Check(bool good, const char* format, ...) {
  char text[500];
  va_list list;
  va_start(list, format);
  std::vsnprintf(text, sizeof text, format, list);
  va_end(list);
  Say("  %s %s", good ? "PASS" : "FAIL", text);
  ++(good ? passed : failed);
  return good;
}

// ---- C++

struct Counted {
  static inline std::atomic<int> living = 0;
  Counted() { ++living; }
  ~Counted() { --living; }
};
thread_local std::unique_ptr<Counted> t_counted;
thread_local int t_number = 7;
std::atomic<int> number_at_end;
struct UsesNumber {
  ~UsesNumber() { number_at_end = t_number; }
};
thread_local UsesNumber t_uses_number;

[[gnu::noinline]] void ThrowDeep(int depth) {
  Counted here;
  if (depth == 0) throw std::runtime_error("thrown");
  ThrowDeep(depth - 1);
}

struct alignas(32) Wide {
  long values[8] = {};
};

void TestLanguage() {
  Say("Now: C++ exceptions and thread variables");
  std::string caught;
  try {
    ThrowDeep(20);
  } catch (const std::exception& error) {
    caught = error.what();
  }
  Check(caught == "thrown" && Counted::living == 0, "an exception passed 21 functions and cleaned up (%d objects left)", Counted::living.load());
  int during = 0;
  std::thread([&] { t_counted = std::make_unique<Counted>(); during = Counted::living; }).join();
  Check(during == 1 && Counted::living == 0, "a thread variable was destroyed with its thread");
  std::thread([] { t_number += 1; [[maybe_unused]] volatile auto* use = &t_uses_number; }).join();
  Check(number_at_end == 8 && t_number == 7, "its destructor can use another thread variable (%d)", number_at_end.load());
  bool aligned = true;
  std::vector<std::unique_ptr<Wide>> wide;
  for (int i = 0; i < 100; ++i) {
    wide.push_back(std::make_unique<Wide>());
    aligned &= reinterpret_cast<uintptr_t>(wide.back().get()) % alignof(Wide) == 0;
  }
  Check(aligned, "objects for 32-byte vectors are aligned");
  Check(rex::string::ShiftJISToUTF8("\x83\x65\x83\x58\x83\x67") == "テスト" && rex::string::UTF8ToShiftJIS("テスト") == "\x83\x65\x83\x58\x83\x67", "Japanese text converted both ways");
}

void TestHeap() {
#ifdef __PROSPERO__
  constexpr size_t kMost = 16;  // malloc keeps what it was given, so an app should not ask for more than it needs
#else
  constexpr size_t kMost = 64;
#endif
  Say("Now: ordinary memory from malloc, up to %zu MB", kMost * 16);
  std::vector<void*> blocks;
  constexpr size_t kBlock = size_t{16} << 20;
  while (blocks.size() < kMost) {
    void* block = std::malloc(kBlock);
    if (!block) break;
    for (size_t i = 0; i < kBlock; i += 4096) static_cast<volatile char*>(block)[i] = 1;
    blocks.push_back(block);
  }
  const size_t megabytes = blocks.size() * 16;
  for (void* block : blocks) std::free(block);
  Check(blocks.size() == kMost, "%zu MB", megabytes);
}

/// ReXGlue lists folders and writes files.
void TestFiles(const std::filesystem::path& game) {
  Say("Now: files");
  std::error_code error;
  int files = 0;
  for (const auto& entry : std::filesystem::directory_iterator(game, error)) files += entry.path().filename() == "default.xex";
  Check(!error && files == 1, "the folder \"game\" can be listed (%d found%s%s)", files, error ? ", " : "", error ? error.message().c_str() : "");
  const std::filesystem::path place = std::filesystem::path(DATA_FOLDER) / "try/file.txt";
  std::filesystem::create_directories(place.parent_path(), error);
  if (FILE* file = std::fopen(place.c_str(), "w")) std::fputs("text", file), std::fclose(file);
  std::filesystem::rename(place, place.parent_path() / "renamed.txt", error);
  Check(!error && std::filesystem::file_size(place.parent_path() / "renamed.txt", error) == 4, "a file was written and renamed in " DATA_FOLDER);
  // Mass Effect gives a finished save its name and asks that no other file is replaced.
  {
    using namespace rex::filesystem;
    const auto put = [&](const char* name, const char* text) {
      if (FILE* file = std::fopen((place.parent_path() / name).c_str(), "w")) std::fputs(text, file), std::fclose(file);
    };
    put("save.tmp", "progress"), put("taken.sav", "old");
    FileSystem files;
    std::string why = "it was not mounted";
    bool moved = false, kept = false;
    if (auto mounted = files.Mount({"\\Device\\Try", ProviderType::kHostDirectory, place.parent_path(), MountFlags::kWritable, {}, {}, {}, {}}); mounted) {
      const auto refused = files.Rename("\\Device\\Try\\save.tmp", "\\Device\\Try\\taken.sav", false);
      kept = !refused && std::filesystem::file_size(place.parent_path() / "taken.sav", error) == 3;
      const auto renamed = files.Rename("\\Device\\Try\\save.tmp", "\\Device\\Try\\new.sav", false);
      why = renamed ? "" : renamed.error().message;
      moved = renamed && std::filesystem::file_size(place.parent_path() / "new.sav", error) == 8 && !std::filesystem::exists(place.parent_path() / "save.tmp", error);
    } else {
      why = mounted.error().message;
    }
    Check(moved, "a game can rename its finished save %s", why.c_str());
    Check(kept, "and that replaces no other file");
    std::filesystem::remove(place.parent_path() / "new.sav", error), std::filesystem::remove(place.parent_path() / "taken.sav", error);
  }
  // A game deletes its old save, a folder with files, before it writes the new one.
  error.clear();
  const auto removed = std::filesystem::remove_all(place.parent_path(), error);
  Check(!error && removed == 2 && !std::filesystem::exists(place.parent_path(), error), "a folder with a file was removed in " DATA_FOLDER "%s%s", error ? ", " : "", error ? error.message().c_str() : "");
}

// ---- ReXGlue's platform layer

std::atomic<rex::u64> spins;
std::atomic<bool> release_spin;
[[gnu::noinline]] void SpinForever() {
  while (!release_spin.load(std::memory_order_relaxed)) spins.fetch_add(1, std::memory_order_relaxed);
}
bool AnyPlace(rex::u64, void*) { return true; }

void TestThreads() {
  using namespace rex::platform;
  Say("Now: ReXGlue threads");
  std::atomic<int> value = 0;
  auto quick = Thread::Create({.stack_size = size_t{16} << 20}, [&] { value = 42; });
  Check(quick && Wait(quick.get(), false, 5s) == WaitResult::kSuccess && value == 42, "a thread ran and ended");

  auto spinner = Thread::Create({}, SpinForever);
  while (spinner && spins < 1000) std::this_thread::sleep_for(1ms);
  if (!Check(spinner != nullptr, "a busy thread runs")) return;
  const bool suspended = spinner->Suspend();
  std::this_thread::sleep_for(20ms);
  const rex::u64 before = spins;
  std::this_thread::sleep_for(50ms);
  const rex::u64 after = spins;
  const bool resumed = spinner->Resume();
  std::this_thread::sleep_for(20ms);
  Check(suspended && resumed && before == after && spins != after, "it can be paused and continued");
  // ReXGlue ends a game's threads this way: a signal makes the thread throw, and the exception runs to its first function.
  const bool taken = spinner->Redirect(AnyPlace, nullptr, [] { throw rex::ThreadStop{7}; });
  const bool ended = Wait(spinner.get(), false, 5s) == WaitResult::kSuccess;
  if (!Check(taken && ended, "it can be stopped from outside (accepted %d, ended %d)", taken, ended)) {
    release_spin = true;
    Wait(spinner.get(), false, 5s);
  }
}

int fiber_visits;
rex::platform::Fiber *main_fiber, *other_fiber;

void TestFibers() {
  using rex::platform::Fiber;
  Say("Now: ReXGlue fibers");
  std::thread([] {
    main_fiber = Fiber::ConvertCurrentThread();
    other_fiber = Fiber::Create(size_t{256} << 10, [](void*) {
      for (;;) {
        try {
          ThrowDeep(3);
        } catch (const std::exception&) {
          ++fiber_visits;
        }
        Fiber::SwitchTo(other_fiber);  // to itself, as Infinite Undiscovery does
        Fiber::SwitchTo(main_fiber);
      }
    }, nullptr);
    for (int i = 0; i < 1000; ++i) Fiber::SwitchTo(other_fiber);
    Fiber::SwitchTo(main_fiber);
    other_fiber->Destroy();
    main_fiber->Destroy();
  }).join();
  Check(fiber_visits == 1000, "%d of 1000 visits, each with an exception inside the fiber", fiber_visits);
}

struct FaultSeen {
  rex::u8* page;
  size_t size;
  std::atomic<int> reads, writes, wrong;
} fault_seen;

bool OnFault(rex::platform::Exception* exception, void*) {
  using Operation = rex::platform::Exception::AccessViolationOperation;
  const auto address = reinterpret_cast<rex::u8*>(exception->GetFaultAddress());
  if (address < fault_seen.page || address >= fault_seen.page + fault_seen.size) return false;
  if (address != fault_seen.page + 0x40) ++fault_seen.wrong;
  ++(exception->GetAccessViolationOperation() == Operation::kWrite ? fault_seen.writes : fault_seen.reads);
  return rex::memory::Protect(fault_seen.page, fault_seen.size, rex::memory::PageAccess::kReadWrite);
}

#ifdef __PROSPERO__
struct sigaction next_action;
void ShowRegisters(int number, siginfo_t* info, void* context) {
  static int shown = 0;
  if (shown++ < 2) {
    const auto& r = rex::platform::detail::RegistersOf(context);
    char text[240];
    const int length = std::snprintf(text, sizeof text, "  Signal %d: trap %u, error %lx, address %lx, state size %ld, float format %lx, owner %lx\n", number,
                                     r.mc_trapno, (unsigned long)r.mc_err, (unsigned long)r.mc_addr, r.mc_len, (unsigned long)r.mc_fpformat, (unsigned long)r.mc_ownedfp);
    WriteLine(text, length);
  }
  next_action.sa_sigaction(number, info, context);
}
#endif

void TestFaults() {
  using namespace rex::memory;
  Say("Now: ReXGlue page faults");
  const size_t page = GetPageSize();
  const FileMappingHandle block = CreateFileMappingHandle(CreateFileMappingName("recompforge_"), page * 4, PageAccess::kReadWrite, true);
  auto* view = block == kFileMappingHandleInvalid ? nullptr : static_cast<rex::u8*>(MapFileView(block, nullptr, page * 4, PageAccess::kReadWrite, 0));
  if (!Check(view != nullptr, "a small block like the guest memory")) return;
  fault_seen.page = view + page;
  fault_seen.size = page;
  rex::platform::ExceptionHandler::Install(OnFault, nullptr);
#ifdef __PROSPERO__
  sigaction(SIGSEGV, nullptr, &next_action);
  struct sigaction show = next_action;
  show.sa_sigaction = ShowRegisters;
  sigaction(SIGSEGV, &show, nullptr);
#endif
  // On its own thread, because ReXGlue gives each thread a separate stack for signals.
  auto thread = rex::platform::Thread::Create({}, [] {
    volatile rex::u8* at = fault_seen.page + 0x40;
    Protect(fault_seen.page, fault_seen.size, PageAccess::kNoAccess);
    [[maybe_unused]] const rex::u8 value = *at;
    Protect(fault_seen.page, fault_seen.size, PageAccess::kReadOnly);
    *at = 5;
  });
  const bool ended = thread && rex::platform::Wait(thread.get(), false, 5s) == rex::platform::WaitResult::kSuccess;
#ifdef __PROSPERO__
  sigaction(SIGSEGV, &next_action, nullptr);
#endif
  rex::platform::ExceptionHandler::Uninstall(OnFault, nullptr);
  Check(ended && fault_seen.reads == 1 && fault_seen.writes == 1 && fault_seen.wrong == 0 && view[page + 0x40] == 5,
        "a read and a write were caught and told apart (%d reads, %d writes, %d wrong addresses)", fault_seen.reads.load(), fault_seen.writes.load(), fault_seen.wrong.load());
  UnmapFileView(block, view, page * 4);
  CloseFileMappingHandle(block, {});
}

void TestClock() {
  Say("Now: ReXGlue clock");
  const auto ticks = rex::Clock::GetHostTickCount();
  const auto start = std::chrono::steady_clock::now();
  std::this_thread::sleep_for(200ms);
  const double counted = double(rex::Clock::GetHostTickCount() - ticks) / double(rex::Clock::GetHostTickFrequency());
  const double real = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
  Check(counted > real * 0.99 && counted < real * 1.01, "it counted %.4f s in %.4f s", counted, real);
}

// ---- The made-up Xbox 360 program

class Watcher final : public rex::log::ILogSink {
 public:
  void Write(const rex::log::Message& message) override {
    if (message.text.find("proto: main started") != message.text.npos) started = true;
    if (message.text.find("proto: worker sum 500500") != message.text.npos) worker = true;
    if (message.text.find("proto: worker joined, sum 500500, language 1") != message.text.npos) joined = true;
    if (message.text.find("proto: last picture") != message.text.npos) last_picture = true;
    if (message.text.find("proto: 120 pictures done") != message.text.npos) pictures = true, first_drawing = Clock::now();
    if (message.text.find("proto: last drawing") != message.text.npos) seconds = std::chrono::duration<double>(Clock::now() - first_drawing).count(), last_drawing = true;
    if (message.text.find("proto: 600 drawings done") != message.text.npos) drawings = true;
    if (const size_t at = message.text.find("the corner of a drawing is "); at != message.text.npos) corner = std::strtoul(std::string(message.text.substr(at + 27, 8)).c_str(), nullptr, 16);
    if (message.text.find("proto: file result 00000000, read 00100000 10000000 12b00000") != message.text.npos) file = true;
    if (message.text.find("proto: sound result 00000000") != message.text.npos) sound = true;
    if (message.text.find("proto: pad part done") != message.text.npos) pad = true;
    if (const size_t at = message.text.find("proto: "); at != message.text.npos && last_drawing) Say("  > %.100s", std::string(message.text.substr(at + 7)).c_str());
    if (message.text.find("Guest memory mapped at") != message.text.npos) mapped = true;
  }
  void Flush() override {}
  using Clock = std::chrono::steady_clock;
  std::atomic<bool> mapped, started, worker, joined, last_picture, pictures, last_drawing, drawings, file, sound, pad;
  Clock::time_point first_drawing;
  std::atomic<double> seconds;
  std::atomic<uint32_t> corner;
};
Watcher watcher;

struct Colour {
  double part[3];
  bool sure = true;  // no for a point on an edge
};

/// The last picture that the program painted: a colour ramp, and a white bar from 952 to 1015.
Colour PaintedAt(int x, int y) {
  if (x >= 952 && x < 1016) return {255, 255, 255};
  return {double(x >> 3), double(y >> 2), 64};
}

/// The last picture that the graphics processor drew for the program. ../tools/xenos_picture.py has the same numbers.
Colour DrawnAt(int x, int y) {
  const double left = (87 / 128.0 * 0.8 - 0.4) * 640;  // step 599 & 255
  const double corner[3][2] = {{320 + left, 576}, {640 + left, 108}, {960 + left, 576}};
  const double px = x + 0.5, py = y + 0.5, area = 640 * 468;
  double share[3];
  bool inside = true, edge = false;
  for (int i = 0; i < 3; ++i) {
    const double *a = corner[(i + 1) % 3], *b = corner[(i + 2) % 3];
    const double distance = (b[0] - a[0]) * (py - a[1]) - (b[1] - a[1]) * (px - a[0]);
    share[i] = distance / area;
    inside &= distance > 0;
    edge |= std::abs(distance) < std::hypot(b[0] - a[0], b[1] - a[1]);
  }
  if (inside || (edge && share[0] > -0.01 && share[1] > -0.01 && share[2] > -0.01)) return {share[0] * 255, share[1] * 255, share[2] * 255, !edge};
  if (x >= 64 && x < 1216 && y >= 396 && y < 468) return {255, 255, 0};
  const int u = x / 20, v = y / 20;
  if ((u >> 3 ^ v >> 3) & 1) return {double(u * 4), double(v * 4), 128};
  return {32, 32, 64};
}

/// Compares the picture that ReXGlue has with what it should be. The program leaves the last one of each part for two seconds.
void CheckPicture(const char* name, Colour (*wanted_at)(int, int), const std::atomic<bool>& ready, const std::atomic<bool>& ended) {
  while (!ready && !ended) std::this_thread::sleep_for(10ms);
  if (!ready) return;
  std::this_thread::sleep_for(500ms);
  rex::gpu::vulkan::TitlePicture picture;
  if (!Check(rex::gpu::vulkan::CopyTitlePicture(picture) && picture.width == 1280 && picture.height == 720, "ReXGlue has the last %s, %u x %u", name, picture.width, picture.height)) return;
  int wrong = 0, compared = 0;
  for (int y = 0; y < 720; ++y) {
    for (int x = 0; x < 1280; ++x) {
      const Colour wanted = wanted_at(x, y);
      if (!wanted.sure) continue;
      ++compared;
      const uint32_t found = picture.pixels[size_t(y) * 1280 + x];
      bool good = true;
      for (int i = 0; i < 3; ++i) good &= std::abs((found >> (10 * i) & 1023) * 255 / 1023.0 - wanted.part[i]) <= 1.5;
      if (!good && wrong++ % 20000 == 0) {
        Say("  at %d, %d: %.0f %.0f %.0f, wanted %.0f %.0f %.0f", x, y, (found & 1023) * 255 / 1023.0, (found >> 10 & 1023) * 255 / 1023.0, (found >> 20 & 1023) * 255 / 1023.0,
            wanted.part[0], wanted.part[1], wanted.part[2]);
      }
    }
  }
  Check(wrong == 0, "%d of %d points of the last %s have the right colour", compared - wrong, compared, name);
}

/// What arrived from the sound output and the pad. Only a person can say what was heard and felt.
void CheckSoundAndPad() {
  const ConsoleReport& r = console_report;
  Check(watcher.file, "it read a 300 MB file at 1, 256 and 299 MB");
  Check(watcher.sound && r.left_only > 100 && r.right_only > 100 && r.both > 100, "the sound output took %u blocks, %u with sound only on the left, %u only on the right, %u on both", r.blocks.load(),
        r.left_only.load(), r.right_only.load(), r.both.load());
  static constexpr struct {
    uint32_t bit;
    const char* name;
  } kNames[] = {{0x4000, "Cross"}, {0x2000, "Circle"}, {0x8000, "Square"}, {0x1000, "Triangle"}, {0x10, "Up"}, {0x40, "Down"}, {0x80, "Left"}, {0x20, "Right"},
                {0x400, "L1"}, {0x800, "R1"}, {0x100, "L2"}, {0x200, "R2"}, {2, "L3"}, {4, "R3"}, {0x100000, "Touch pad"}, {8, "Options"}};
  int seen = 0;
  std::string missing;
  for (const auto& name : kNames) {
    if (r.buttons & name.bit) ++seen;
    else missing += std::string(" ") + name.name + ",";
  }
  Check(watcher.pad && seen > 0, "%d of 16 buttons arrived, %u readings, %u failed", seen, r.readings.load(), r.bad_readings.load());
  if (!missing.empty()) Say("  Not pressed:%s all others arrived", missing.c_str());
  Say("  Sticks: left %d to %d and %d to %d, right %d to %d and %d to %d. Hardest press: L2 %d, R2 %d. All button bits: %x", r.low[0].load(), r.high[0].load(), r.low[1].load(),
      r.high[1].load(), r.low[2].load(), r.high[2].load(), r.low[3].load(), r.high[3].load(), r.trigger[0].load(), r.trigger[1].load(), r.buttons.load());
  Check(r.vibrations > 0 && r.bad_vibrations == 0, "the motors were set %u times, %u refused", r.vibrations.load(), r.bad_vibrations.load());
}

void RunAll(int argc, char** argv) {
  Say("Started as %s", argc > 0 && argv && argv[0] ? argv[0] : "(no name)");
  TestLanguage();
  TestHeap();
  TestClock();
  TestThreads();
  TestFibers();
  TestFaults();

  Say("Now: the recompiled test program");
  const std::filesystem::path folder = FindProgramFolder(argc > 0 && argv ? argv[0] : nullptr);
  if (Check(!folder.empty(), "the folder \"game\" was found in %s", folder.empty() ? "no place" : folder.c_str())) {
    TestFiles(folder / "game");
#ifdef __PROSPERO__
    Say("  hiding the start picture: 0x%08x", unsigned(sceSystemServiceHideSplashScreen()));
#endif
    int code = -1;
    Say("  On the screen: about 5 seconds of a colour ramp with a moving white bar, then about 15 seconds of a triangle moving over a pattern.");
    Say("  Then three tones, and up to a minute in which the pad moves the triangle.");
    std::atomic<bool> ended = false;
    std::thread picture_check([&] {
      CheckPicture("painted picture", PaintedAt, watcher.last_picture, ended);
      CheckPicture("drawn picture", DrawnAt, watcher.last_drawing, ended);
    });
    {
      const auto guard = rex::GetLogger().AddSink(watcher);
      code = RunReXGlue(folder, "debug", {"--gpu.xenos.readback_resolve=auto", "--gpu.vulkan.quick_pipelines=true", "--gpu.vulkan.pipeline_halves=true",
                                             "--gpu.vulkan.find_shaders_early=true", "--gpu.vulkan.driver_results_folder=" DATA_FOLDER "/driver-results",
                                             // The second thread writes the driver's part of the draws, as for a game.
                                             "--gpu.vulkan.recording_thread=true", "--gpu.vulkan.recorder_writes_descriptors=true", "--gpu.vulkan.recorder_begins_commands=true"});
    }
    ended = true;
    picture_check.join();
    Check(watcher.mapped, "4.5 GB of guest memory in place");
    Check(watcher.started, "its first function ran");
    Check(watcher.worker, "its second thread added 1 to 1000 (500500)");
    Check(watcher.joined, "the first thread waited for it and read the console language");
    Check(watcher.pictures, "it showed 120 painted pictures");
    Check(watcher.drawings, "it showed 600 pictures drawn with Xbox 360 shaders, %.1f a second", watcher.seconds > 0 ? 600 / watcher.seconds : 0.0);
    const auto& counts = rex::gpu::vulkan::picture_counts;
    Check(counts.shaders_made > 0 && counts.shaders_improved > 0, "it made %u shaders quickly, and optimized ones took the place of %u", counts.shaders_made.load(), counts.shaders_improved.load());
    std::error_code results_error;
    Check(std::filesystem::file_size(DATA_FOLDER "/driver-results/4D5307E7.driver", results_error) > 40 && !results_error, "it kept what the driver made of the shaders for the next start");
    Check(counts.halves_made > 0, "it made %u halves of shaders, and knew %u already", counts.halves_made.load(), counts.halves_known.load());
    Check(watcher.corner == 0xff202040, "ReXGlue noticed that the program reads a drawing, and gave it back (%08x)", watcher.corner.load());
    CheckSoundAndPad();
    Check(exit_reason >= 0 && code == 0, "it ended by itself and ReXGlue shut down (reason %d, code %d)", exit_reason.load(), code);
  }
}

}  // namespace

int main(int argc, char** argv) {
  trigger_menu.Set(TriggerSetting({TriggerKind::kPedals, kTriggerFeels[0].first}));
  OpenLog("test.log");
  Say("PS5 RecompForge ReXGlue test, build " BUILD_ID ", ReXGlue 0.16.1");
  WatchForCrashes();
  std::atomic<bool> finished = false;
  std::thread limit([&] {
    for (int i = 0; i < 1800 && !finished; ++i) std::this_thread::sleep_for(100ms);
    if (finished) return;
    Say("RESULT stopped after 180 seconds, %d passed, %d FAILED", passed, failed);
    Notify("stopped after 180 seconds, see test.log");
    EndNow();
  });
  SayMemory();
  static const int s_argc = argc;
  static char** const s_argv = argv;
  Check(RunOnDeepStack([](void*) -> void* { return RunAll(s_argc, s_argv), nullptr; }), "a thread with a 16 MB stack");
  finished = true;
  limit.join();
  Say("RESULT %d passed, %d FAILED", passed, failed);
  char result[80];
  std::snprintf(result, sizeof result, "%d passed, %d FAILED", passed, failed);
  Notify(result);
  CloseApp();
  return failed ? 1 : 0;
}
