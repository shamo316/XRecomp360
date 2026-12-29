// SPDX-License-Identifier: GPL-3.0-or-later
// Text, checks and crash reports for the test programs. ../../rexglue/app/main.cpp has the same crash report.
#pragma once
#include <csignal>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>

#include <unistd.h>
#ifdef __PROSPERO__
#include <ucontext.h>
#endif

inline FILE* log_file;
inline int passed, failed;

inline void Say(const char* format, ...) {
  char line[600];
  va_list list;
  va_start(list, format);
  std::vsnprintf(line, sizeof line, format, list);
  va_end(list);
#ifndef INSTALLED_APP  // nobody sees the text of an installed app, so it only goes to the log file
  std::printf("%s\n", line);
  std::fflush(stdout);
#endif
  if (log_file) {
    std::fprintf(log_file, "%s\n", line);
    std::fflush(log_file);
  }
}

inline bool Check(bool good, const char* format, ...) {
  char text[500];
  va_list list;
  va_start(list, format);
  std::vsnprintf(text, sizeof text, format, list);
  va_end(list);
  Say("  %s %s", good ? "PASS" : "FAIL", text);
  ++(good ? passed : failed);
  return good;
}

inline constexpr int kCrashSignals[] = {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGSYS, SIGTRAP};

#ifdef INSTALLED_APP
extern "C" int sceKernelSendNotificationRequest(uint32_t device, void* request, size_t size, int wait);

/// Shows a message in the corner of the screen.
inline void Notify(const char* text) {
  static struct {
    uint8_t unknown[45];
    char message[3075];
  } request;
  std::snprintf(request.message, sizeof request.message, "%s", text);
  sceKernelSendNotificationRequest(0, &request, sizeof request, 0);
}
#else
inline void Notify(const char*) {}
#endif

[[noreturn]] inline void EndNow() {
  for (int number : kCrashSignals) signal(number, SIG_DFL);
  kill(getpid(), SIGKILL);
  _exit(1);
}

#ifdef __PROSPERO__
extern "C" __attribute__((visibility("hidden"))) unsigned char __image_start[], __text_end[];

inline void WriteLine(const char* text, int length) {
  [[maybe_unused]] ssize_t written = 0;
#ifndef INSTALLED_APP
  written = write(1, text, static_cast<size_t>(length));
#endif
  if (log_file) written = write(fileno(log_file), text, static_cast<size_t>(length));
}

/// Prints places in the program as distances from its start, which can be looked up in the copy with symbols.
inline void OnCrash(int number, siginfo_t* info, void* context) {
  for (int other : kCrashSignals) signal(other, SIG_DFL);  // a second crash ends the program at once
  // The console puts the registers 64 bytes into the signal data.
  const auto& r = *reinterpret_cast<const mcontext_t*>(static_cast<const char*>(context) + 64);
  const auto start = reinterpret_cast<uintptr_t>(__image_start), end = reinterpret_cast<uintptr_t>(__text_end);
  char text[200];
  WriteLine(text, std::snprintf(text, sizeof text, "CRASH signal %d at +%lx (%lx), address %p, error %lx\n", number, (unsigned long)(r.mc_rip - start),
                                (unsigned long)r.mc_rip, info->si_addr, (unsigned long)r.mc_err));
  WriteLine("RESULT stopped by a crash, the places follow\n", 45);
  const auto* stack = reinterpret_cast<const uintptr_t*>(r.mc_rsp & ~7L);
  for (int i = 0, shown = 0; i < 1500 && shown < 40; ++i) {
    if (stack[i] <= start || stack[i] >= end) continue;
    WriteLine(text, std::snprintf(text, sizeof text, "  stack +%lx\n", (unsigned long)(stack[i] - start)));
    ++shown;
  }
  Notify("RecompForge graphics test: it crashed, see test.log");
  EndNow();
}
#endif

inline void WatchForCrashes() {
#ifdef __PROSPERO__
  struct sigaction action{};
  action.sa_sigaction = OnCrash;
  action.sa_flags = SA_SIGINFO | SA_ONSTACK;
  sigemptyset(&action.sa_mask);
  for (int number : kCrashSignals) sigaction(number, &action, nullptr);
#endif
}
