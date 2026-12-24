// SPDX-License-Identifier: GPL-3.0-or-later
// PS5 RecompForge: a recompiled game as an installed app. It runs until the game or the console ends it, and writes game.log.
#include "gpu/xenos/host/title_picture.h"

#include "console_drivers.h"
#define KEEP_LOGS 4  // game.log.1 is the run before
#include "shell.h"

namespace {

/// Copies ReXGlue's own messages into the log, up to a limit so that a message in every picture cannot fill the storage.
class LogCopy final : public rex::log::ILogSink {
 public:
  void Write(const rex::log::Message& message) override {
    if (message.level < rex::log::Level::kInfo) return;
    const int number = ++lines_;
    if (number == kMost) Say("From here on only errors are written.");
    if (number >= kMost && (message.level < rex::log::Level::kError || number >= 2 * kMost)) return;
    const double time = std::chrono::duration<double>(std::chrono::steady_clock::now() - start_).count();
    Say("%8.2f %d %.*s: %.*s", time, int(message.level), int(message.category.size()), message.category.data(), int(std::min<size_t>(message.text.size(), 500)), message.text.data());
  }
  void Flush() override {}

 private:
  static constexpr int kMost = 20000;
  std::atomic<int> lines_ = 0;
  std::chrono::steady_clock::time_point start_ = std::chrono::steady_clock::now();
};
LogCopy log_copy;

#ifndef __PROSPERO__
/// Linux only: PICTURES=<folder> writes the game's picture there every 10 seconds.
void WritePicture(int seconds) {
  const char* folder = std::getenv("PICTURES");
  rex::gpu::vulkan::TitlePicture picture;
  if (!folder || !rex::gpu::vulkan::CopyTitlePicture(picture)) return;
  char path[300];
  std::snprintf(path, sizeof path, "%s/%04d.ppm", folder, seconds);
  FILE* file = std::fopen(path, "wb");
  if (!file) return;
  std::fprintf(file, "P6 %u %u 255\n", picture.width, picture.height);
  for (const uint32_t pixel : picture.pixels) {
    for (int i = 0; i < 3; ++i) std::fputc(int(pixel >> (10 * i) & 1023) >> 2, file);
  }
  std::fclose(file);
}
#endif

void RunGame(const char* argument) {
  const std::filesystem::path folder = FindProgramFolder(argument);
  if (folder.empty()) {
    Say("The file game/default.xex was not found.");
    Notify("the game's files are missing, copy the whole folder again");
    return;
  }
#ifdef __PROSPERO__
  Say("Hiding the start picture: 0x%08x", unsigned(sceSystemServiceHideSplashScreen()));
#endif
  std::atomic<bool> ended = false;
  std::thread pulse([&] {  // shows later whether the program still ran, and what it had left
    for (int tenths = 1; !ended; ++tenths) {
      std::this_thread::sleep_for(100ms);
#ifndef __PROSPERO__
      if (tenths % 100 == 0) WritePicture(tenths / 10);
#endif
      if (tenths % 300) continue;
      Say("Running for %d s, %u sound blocks, %u pad readings", tenths / 10, console_report.blocks.load(), console_report.readings.load());
      SayMemory();
    }
  });
  int code = -1;
  {
    const auto guard = rex::GetLogger().AddSink(log_copy);
    code = RunReXGlue(folder, "info");
  }
  ended = true;
  pulse.join();
  Say("RESULT the game ended (reason %d, code %d)", exit_reason.load(), code);
  if (exit_reason < 0) Notify("the game did not start, see game.log");
}

}  // namespace

int main(int argc, char** argv) {
  OpenLog("game.log");
  Say("PS5 RecompForge, " GAME_NAME ", build " BUILD_ID ", ReXGlue 0.15.0");
  WatchForCrashes();
  Say("Processor cores: %u", std::thread::hardware_concurrency());
  SayMemory();
  static const char* const argument = argc > 0 && argv ? argv[0] : nullptr;
  if (!RunOnDeepStack([](void*) -> void* { return RunGame(argument), nullptr; })) Say("The main thread could not be started.");
  if (log_file) std::fclose(log_file);
  log_file = nullptr;
  return 0;
}
