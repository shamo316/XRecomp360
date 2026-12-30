// SPDX-License-Identifier: GPL-3.0-or-later
// What game.log says about a crash. People post that file, so nothing that comes from the memory of the game or the console is copied into it:
// a register or a word on the stack can hold a piece of a name, a path or a network address. Values are described instead, see DescribeValue.
// tests/crash_report.cpp lets a program crash on Linux with made-up names in all these places and looks for them in the result.
#pragma once
#include <algorithm>
#include <atomic>
#include <chrono>
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <cxxabi.h>
#include <exception>
#include <system_error>
#include <thread>
#include <typeinfo>

#include <pthread.h>
#include <unistd.h>
#include <unwind.h>

#include "place_names.h"

#ifdef __PROSPERO__
#include "base/signal_registers_ps5.h"
#else
#include <ucontext.h>
#endif

/// Set before the first crash.
struct CrashSetup {
  uintptr_t start = 0, end = 0;  // of the program's code
  const char* names_file = "";
  int (*log)() = [] { return -1; };              // the file of game.log, or -1
  void (*notify)(const char* text) = nullptr;    // on the console's screen
  const char* game = "";                         // which game this is, see game_name.h
  uint32_t title_id = 0;                         // the same for the screen, where the name in front is the short one
  const char* last_words = "";                   // the message with which ReXGlue gave up, only for the screen
  void (*say_threads)(void (*write)(const char* text, int length)) = nullptr;  // what the threads do, from what_runs.h
};
inline CrashSetup crash_setup;

struct CrashRegisters {
  uint64_t place, error, values[16];
};
inline constexpr const char* kRegisterNames[16] = {"rax", "rcx", "rdx", "rbx", "rsp", "rbp", "rsi", "rdi", "r8", "r9", "r10", "r11", "r12", "r13", "r14", "r15"};
inline constexpr int kStackRegister = 4;

inline CrashRegisters ReadCrashRegisters(void* context) {
#ifdef __PROSPERO__
  const auto& r = rex::platform::detail::RegistersOf(context);
  const auto u = [](auto value) { return static_cast<uint64_t>(value); };
  return {u(r.mc_rip), u(r.mc_err), {u(r.mc_rax), u(r.mc_rcx), u(r.mc_rdx), u(r.mc_rbx), u(r.mc_rsp), u(r.mc_rbp), u(r.mc_rsi), u(r.mc_rdi), u(r.mc_r8), u(r.mc_r9), u(r.mc_r10), u(r.mc_r11), u(r.mc_r12), u(r.mc_r13), u(r.mc_r14), u(r.mc_r15)}};
#else
  const auto& g = static_cast<ucontext_t*>(context)->uc_mcontext.gregs;
  CrashRegisters r{uint64_t(g[REG_RIP]), uint64_t(g[REG_ERR]), {}};
  const int from[16] = {REG_RAX, REG_RCX, REG_RDX, REG_RBX, REG_RSP, REG_RBP, REG_RSI, REG_RDI, REG_R8, REG_R9, REG_R10, REG_R11, REG_R12, REG_R13, REG_R14, REG_R15};
  for (int i = 0; i < 16; ++i) r.values[i] = uint64_t(g[from[i]]);
  return r;
#endif
}

/// Whether this can be a few letters, one byte each or two, as a short name on the stack is. A real place is seldom taken for text.
inline bool LooksLikeText(uint64_t value) {
  int letters = 0;
  for (int i = 0; i < 8; ++i) {
    const auto byte = static_cast<uint8_t>(value >> 8 * i);
    if (!byte) continue;
    const auto next = i < 7 ? static_cast<uint8_t>(value >> 8 * (i + 1)) : 0;
    if (byte >= 0xC2 && byte <= 0xF4 && next >= 0x80 && next < 0xC0) {  // a letter of UTF-8 with more than one byte
      ++letters;
      while (i < 7 && (static_cast<uint8_t>(value >> 8 * (i + 1)) & 0xC0) == 0x80) ++i;
    } else if (byte < ' ' || byte > '~') {
      return false;
    }
    ++letters;
  }
  return letters >= 2;
}

/// Whether this can be the address of a device in a home network, as it lies in memory, or 10.0.x.x as a number.
inline bool LooksLikeNetworkAddress(uint64_t value) {
  const auto a = static_cast<uint8_t>(value), b = static_cast<uint8_t>(value >> 8);
  if (value >> 16 == 0x0A00) return true;
  return value >> 32 == 0 && value > 0xFFFFFF && (a == 10 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b < 32) || (a == 169 && b == 254));
}

/// Whether a word is most likely a place in the program, and no data that looks like one.
inline bool IsPlaceInProgram(uint64_t value) {
  return value > crash_setup.start && value < crash_setup.end && !LooksLikeText(value) && !LooksLikeNetworkAddress(value);
}

/// What a value is, without the value itself when it can be data: small numbers and places in the program are written, of an address in the
/// game's memory only its beginning. The game's own address 00000000 lies at 400000000, and its physical memory behind the 4 GB of that.
struct DescribeValue {
  char text[40];
  DescribeValue(uint64_t value, uint64_t stack) {
    constexpr uint64_t kGame = 0x400000000, kGameEnd = 0x520000000;
    const uint64_t in_game = value - kGame;
    if (value < 0x10000) Write("%lx", value);
    else if (IsPlaceInProgram(value)) Write("+%lx", value - crash_setup.start);
    else if (stack && value >> 21 == stack >> 21) Write("stack");
    else if (value < kGame || value >= kGameEnd) Write("other");
    else if (in_game < 0x10000) Write("game %08lx", in_game);
    else if (LooksLikeText(in_game >> 16)) Write("game %02lxxxxxxx", in_game >> 24);
    else Write("game %04lxxxxx", in_game >> 16);
  }

 private:
  void Write(const char* format, uint64_t value = 0) { std::snprintf(text, sizeof text, format, static_cast<unsigned long>(value)); }
};

/// On the console _exit was refused with signal 12, so this ends the program in the hardest way first.
[[noreturn]] inline void EndNow() {
  for (int number : {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGSYS, SIGTRAP}) signal(number, SIG_DFL);
  kill(getpid(), SIGKILL);
  _exit(1);
}

inline void WriteLine(const char* text, int length) {
  if (const int log = crash_setup.log(); log >= 0) [[maybe_unused]] ssize_t written = write(log, text, static_cast<size_t>(length));
}
inline void SyncLog() {
  if (const int log = crash_setup.log(); log >= 0) fsync(log);
}

/// One place in the program: its distance from the start, and its name from the file that ../tools/place_names.py makes.
inline void WritePlace(const char* title, uintptr_t place, PlaceNames& names) {
  char text[260];
  uint64_t into = 0;
  const char* name = names.Find(place, into);
  WriteLine(text, std::min<int>(sizeof text - 1, name ? std::snprintf(text, sizeof text, "  %s +%lx %s+%lx\n", title, (unsigned long)place, name, (unsigned long)into)
                                                      : std::snprintf(text, sizeof text, "  %s +%lx\n", title, (unsigned long)place)));
}

/// The functions that called each other up to here, the innermost first. Unlike the words on the stack these are only the real ones.
/// Not for a signal: the way out of its handler is not known.
inline void WriteCalls() {
  struct Walk {
    PlaceNames names{crash_setup.names_file};
    int left = 60;
  } walk;
  WriteLine("Calls up to here:\n", 18);
  _Unwind_Backtrace([](_Unwind_Context* context, void* data) {
    auto& walk = *static_cast<Walk*>(data);
    const uintptr_t place = _Unwind_GetIP(context);
    if (place > crash_setup.start && place < crash_setup.end) WritePlace("call", place - crash_setup.start, walk.names);
    else WriteLine("  call outside the program\n", 27);
    return --walk.left ? _URC_NO_REASON : _URC_END_OF_STACK;
  }, &walk);
  SyncLog();
}

/// The kind of the exception that ends the program, and its number if it is an error of the system. Not what it says, because that can be a path
/// or a name.
inline void DescribeException(char* text, size_t size) {
  const std::type_info* type = abi::__cxa_current_exception_type();
  if (!type) {
    std::snprintf(text, size, "CRASH the program ended itself without an exception");
    return;
  }
  try {
    std::rethrow_exception(std::current_exception());
  } catch (const std::system_error& error) {
    std::snprintf(text, size, "CRASH an exception was not caught, of the kind %.100s, error %d of %.20s", type->name(), error.code().value(), error.code().category().name());
  } catch (...) {
    std::snprintf(text, size, "CRASH an exception was not caught, of the kind %.100s", type->name());
  }
}

/// Prints places in the program as distances from its start, which can be looked up in the copy with symbols. The first ones are also shown
/// on the screen, so that a photo is enough to start with: the log of an installed app can be hard to get.
inline void OnCrash(int number, siginfo_t* info, void* context) {
  using namespace std::chrono_literals;
  // A second crash of this thread, such as one in this function, ends the program at once. The other threads go on meanwhile: their writes to
  // watched memory arrive as the same signal and are no crash, so the handlers stay. One that crashes too waits here for the end.
  static std::atomic<pthread_t> crashed{};
  if (pthread_t none{}; !crashed.compare_exchange_strong(none, pthread_self())) {
    if (none == pthread_self()) EndNow();
    for (;;) std::this_thread::sleep_for(1s);
  }
  const CrashRegisters r = ReadCrashRegisters(context);
  const uint64_t stack_place = r.values[kStackRegister];
  const auto notify = [](const char* text) {
    if (crash_setup.notify) crash_setup.notify(text);
  };
  const bool is_inside = r.place >= crash_setup.start && r.place < crash_setup.end;
  char place[24], text[600];
  if (is_inside) std::snprintf(place, sizeof place, "+%lx", (unsigned long)(r.place - crash_setup.start));
  else std::snprintf(place, sizeof place, "%s", DescribeValue(r.place, stack_place).text);  // such as 0 after a call of a missing function
  // An address of the game is the one that its own code used.
  const DescribeValue address(reinterpret_cast<uint64_t>(info->si_addr), stack_place);
  WriteLine(text, std::snprintf(text, sizeof text, "CRASH signal %d at %s, address %s, error %lx\n", number, place, address.text, (unsigned long)r.error));
  if (crash_setup.game[0]) WriteLine(crash_setup.game, int(std::strlen(crash_setup.game))), WriteLine("\n", 1);
  SyncLog();
  // Before the stack is read, because that can fail.
  std::snprintf(text, sizeof text, "crash %d at %s, address %s, title %08lX", number, place, address.text, (unsigned long)crash_setup.title_id);
  notify(text);
  if (crash_setup.last_words[0]) notify(crash_setup.last_words);
  int size = std::snprintf(text, sizeof text, "Registers:");
  for (int i = 0; i < 16; ++i) size += std::snprintf(text + size, sizeof text - size_t(size), "%s %s %s", i ? "," : "", kRegisterNames[i], DescribeValue(r.values[i], stack_place).text);
  WriteLine(text, size + std::snprintf(text + size, sizeof text - size_t(size), "\n"));
  PlaceNames names(crash_setup.names_file);
  WriteLine("RESULT stopped by a crash, the places follow\n", 45);
  if (is_inside) WritePlace("at", r.place - crash_setup.start, names);
  // Everything on the stack that looks like a place in the program. The stacks of threads_ps5.c end at a multiple of 2 MB, with nothing behind.
  const auto* stack = reinterpret_cast<const uint64_t*>(stack_place & ~7L);
  const auto* stack_end = reinterpret_cast<const uint64_t*>((stack_place | 0x1FFFFF) + 1);
  char places[160] = "stack";
  size_t used = std::strlen(places);
  for (int i = 0, shown = 0; i < 4000 && shown < 60 && stack + i < stack_end; ++i) {
    if (!IsPlaceInProgram(stack[i])) continue;
    const auto found = static_cast<unsigned long>(stack[i] - crash_setup.start);
    uint64_t into = 1;
    if (names.Find(found, into) && into == 0) continue;  // the start of a function is a pointer to it, and no call came from there
    WritePlace("stack", found, names);
    if (++shown <= 12) used += static_cast<size_t>(std::snprintf(places + used, sizeof places - used, " %lx", found));
  }
  SyncLog();
  notify(places);
  // Last, because these read more. If that fails, everything above is there.
  if (crash_setup.say_threads) crash_setup.say_threads(WriteLine);
  SyncLog();
  EndNow();
}
