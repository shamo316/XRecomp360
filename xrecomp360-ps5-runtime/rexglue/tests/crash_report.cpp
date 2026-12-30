// SPDX-License-Identifier: GPL-3.0-or-later
// Lets a program crash with made-up names in the registers, on the stack, in the address, in the names of the threads and in an exception, and
// looks for them in the report of app/crash_report.h and app/what_runs.h: as text, and as the digits of a number. Nothing may be found, and what
// helps to find the cause must still be there. usage: crash_report <work folder>
#include "../app/crash_report.h"
#include "../app/what_runs.h"

#include <rex/ppc/context.h>

#include <cstdlib>
#include <fcntl.h>
#include <filesystem>
#include <fstream>
#include <functional>
#include <sstream>
#include <stdexcept>
#include <sys/mman.h>
#include <sys/wait.h>

namespace {

constexpr const char* kSecrets[] = {"GamerTagJo", "Zoe", "Bob", "Zo\xC3\xAB", "/home/jodoe/Games/", "C:\\Users\\JoDoe\\", "JoDoeSave01", "ConsoleOwner", "DeviceIdQ7", "203.0.113.23"};
constexpr uint64_t kStart = 0x400000, kEnd = 0x20000000;  // so that short texts and network addresses fall into the program
int log_file = -1, failures = 0;
uint64_t values[8], *stack_words;
int stack_count;

uint64_t Word(const char* text, bool backwards = false) {
  uint64_t value = 0;
  const size_t size = std::min<size_t>(std::strlen(text), 8);
  for (size_t i = 0; i < size; ++i) value |= uint64_t(uint8_t(text[i])) << 8 * (backwards ? size - 1 - i : i);
  return value;
}
uint64_t Wide(const char* text) {
  uint64_t value = 0;
  for (int i = 0; i < 4 && text[i]; ++i) value |= uint64_t(uint8_t(text[i])) << 16 * i;
  return value;
}
constexpr uint64_t Net(int a, int b, int c, int d) { return uint64_t(a) | uint64_t(b) << 8 | uint64_t(c) << 16 | uint64_t(d) << 24; }
constexpr uint64_t NetNumber(int a, int b, int c, int d) { return Net(d, c, b, a); }

/// Every number that must not be readable from the report.
std::vector<uint64_t> SecretNumbers() {
  std::vector<uint64_t> all;
  for (const char* text : kSecrets) for (const bool backwards : {false, true}) all.push_back(Word(text, backwards));
  all.insert(all.end(), {Wide("Bob"), Wide("Game"), Net(192, 168, 1, 23), Net(10, 0, 0, 23), Net(172, 16, 4, 5), NetNumber(192, 168, 1, 23), NetNumber(10, 0, 0, 23), NetNumber(172, 16, 4, 5)});
  return all;
}

void Check(bool good, const std::string& what, const std::string& report) {
  if (good) return;
  ++failures;
  std::printf("FAIL %s\n%s\n", what.c_str(), report.c_str());
}

std::string Hex(uint64_t value) {
  char text[20];
  std::snprintf(text, sizeof text, "%lx", (unsigned long)value);
  return text;
}

/// Runs this in a process of its own and returns its report, with what it showed on the screen behind it.
std::string Crash(const std::string& folder, const char* name, const std::function<void()>& run) {
  const std::string path = folder + "/" + name + ".log";
  if (const pid_t child = fork(); child == 0) {
    log_file = open(path.c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_APPEND, 0600);
    crash_setup = {.start = kStart, .end = kEnd, .names_file = "", .log = [] { return log_file; }, .notify = [](const char* text) {
                     const std::string line = std::string("SCREEN ") + text + "\n";
                     WriteLine(line.c_str(), int(line.size()));
                   }, .game = "Game: A made-up game, title ID 4D5307E7", .title_id = 0x4D5307E7, .last_words = "", .say_threads = WhatRuns::SayNow};
    struct sigaction action{};
    action.sa_sigaction = OnCrash;
    action.sa_flags = SA_SIGINFO;
    for (int number : {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP}) sigaction(number, &action, nullptr);
    run();
    _exit(3);
  } else {
    int status = 0;
    waitpid(child, &status, 0);
    std::stringstream text;
    text << std::ifstream(path).rdbuf();
    Check(WIFSIGNALED(status) && WTERMSIG(status) == SIGKILL, std::string(name) + ": the report did not reach its end", text.str());
    return text.str();
  }
}

void LookForSecrets(const std::string& name, const std::string& report) {
  for (const char* secret : kSecrets) {
    Check(report.find(secret) == std::string::npos, name + ": found the text " + secret, report);
  }
  for (const uint64_t number : SecretNumbers()) {
    // As it is, as a distance from the start of the program or of the game's memory, and cut to the size of an address of the game.
    for (const uint64_t form : {number, number - kStart, number + kStart, number - 0x400000000, number + 0x400000000, number & 0xFFFFFFFF, number >> 32}) {
      if (form > 0xFFFF) Check(report.find(Hex(form)) == std::string::npos, name + ": found the number " + Hex(form), report);
    }
  }
}

/// Puts the numbers into registers and writes to the address.
[[gnu::noinline]] void CrashInRegisters(uint64_t address) {
  asm volatile(
      "mov %[v], %%rax\n mov 0(%%rax), %%rbx\n mov 8(%%rax), %%rcx\n mov 16(%%rax), %%r8\n mov 24(%%rax), %%r9\n mov 32(%%rax), %%r12\n mov 40(%%rax), %%r13\n"
      "mov 48(%%rax), %%r14\n mov 56(%%rax), %%r15\n mov %[a], %%rdx\n movl $1, (%%rdx)\n"
      :: [v] "r"(values), [a] "r"(address) : "rax", "rbx", "rcx", "rdx", "r8", "r9", "r12", "r13", "r14", "r15", "memory");
}

/// The words for the stack lie in the function that calls the other one, so they are above the end of the stack.
[[gnu::noinline]] void CrashWith(uint64_t address) {
  uint64_t room[64];
  for (int i = 0; i < 64; ++i) room[i] = i < stack_count ? stack_words[i] : 0;
  asm volatile("" :: "r"(room) : "memory");
  CrashInRegisters(address);
  asm volatile("" :: "r"(room) : "memory");
}

/// On a thread with a stack that ends at a multiple of 2 MB, as on the console.
void OnThread(const std::function<void()>& run) {
  constexpr size_t kSize = 2 << 20;
  auto* room = static_cast<char*>(mmap(nullptr, 2 * kSize, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0));
  pthread_attr_t attributes;
  pthread_attr_init(&attributes);
  pthread_attr_setstack(&attributes, reinterpret_cast<void*>((reinterpret_cast<uintptr_t>(room) + kSize - 1) & ~(kSize - 1)), kSize);
  pthread_t thread;
  pthread_create(&thread, &attributes, [](void* data) -> void* { return (*static_cast<const std::function<void()>*>(data))(), nullptr; }, const_cast<std::function<void()>*>(&run));
  pthread_join(thread, nullptr);
}

struct PersonalError : std::runtime_error {
  using std::runtime_error::runtime_error;
};

}  // namespace

int main(int, char** argv) {
  const std::string folder = argv[1];
  std::vector<uint64_t> secrets = SecretNumbers();

  // Eight numbers at a time in the registers, all on the stack, and each as the address and as the end of an address in the game's memory.
  for (size_t i = 0; i < secrets.size(); ++i) {
    for (int k = 0; k < 8; ++k) values[k] = secrets[(i + size_t(k)) % secrets.size()];
    if (i % 2) for (uint64_t& value : values) value = 0x400000000 + (value & 0xFFFFFFFF);
    stack_words = secrets.data(), stack_count = int(secrets.size());
    const uint64_t address = i % 4 < 2 ? secrets[i] : 0x400000000 + (secrets[i] & 0xFFFFFFFF);
    LookForSecrets("numbers " + std::to_string(i), Crash(folder, "numbers", [&] { OnThread([&] { CrashWith(address); }); }));
  }

  // What helps must stay: a small address, one of the game near 0, places in the program and the beginning of an address of the game.
  uint64_t places[] = {kStart + 0x1234567, kStart + 0x89abcd1, Word("Bob"), Net(10, 0, 0, 23)};
  stack_words = places, stack_count = 4;
  const uint64_t useful[8] = {0x3b4, kStart + 0x1234567, 0x4f6411230, 0x40000b3b4, 0xdeadbeefcafe, 1, 0, 0x5123456780 & 0x5ffffffff};
  std::copy_n(useful, 8, values);
  std::string report = Crash(folder, "useful", [&] { OnThread([] { CrashWith(0xB3B4); }); });
  for (const char* part : {"CRASH signal 11 at ", "address b3b4, error 6\nGame: A made-up game, title ID 4D5307E7\n", ", title 4D5307E7\n", "rbx 3b4,", "rcx +1234567,", "r8 game f641xxxx,", "r9 game 0000b3b4,", "r12 other,", "r13 1,", "rsp stack,",
                           "RESULT stopped by a crash, the places follow\n", "  stack +1234567\n", "  stack +89abcd1\n", "SCREEN crash 11 at ", "SCREEN stack ", "The graphics thread was at: "}) {
    Check(report.find(part) != std::string::npos, std::string("useful: missing ") + part, report);
  }
  LookForSecrets("useful", report);
  std::printf("%s", report.c_str());

  stack_count = 0;
  report = Crash(folder, "missing", [&] { OnThread([] { reinterpret_cast<void (*)()>(uintptr_t(values[6]))(); }); });
  Check(report.find("CRASH signal 11 at 0, address 0, ") != std::string::npos, "missing: the missing function", report);

  // Two threads of the game with personal names. The first call of a waiting thread is a register that can hold anything.
  PPCContext contexts[2]{};
  std::vector<uint8_t> stack(0x1000);
  const auto store = [&](uint32_t at, uint32_t value) { value = __builtin_bswap32(value), std::memcpy(&stack[at], &value, 4); };
  contexts[0].lr = 0x82A16A28, contexts[0].r1.u32 = 0x70000100;
  store(0x100, 0x70000200), store(0x1F8, 0x827E8EF0), store(0x200, 0);
  contexts[1].lr = uint32_t(Word("Zoe1")), contexts[1].r1.u32 = 0x70000100;
  report = Crash(folder, "threads", [&] {
    OnThread([&] {
      auto& activity = rex::kernel::thread_activity;
      std::atomic<bool> ready = false;
      std::thread other([&] {
        activity.Enter(7, 0x82000100, "ConsoleOwner", &contexts[1], stack.data(), 0x70000000, 0x70001000);
        ready = true;
        for (;;) pause();
      });
      while (!ready) std::this_thread::yield();
      activity.Enter(6, 0x82001000, "Load GamerTagJo", &contexts[0], stack.data(), 0x70000000, 0x70001000);
      CrashWith(0xB3B4);
    });
  });
  LookForSecrets("threads", report);
  Check(report.find(Hex(Word("Zoe1"))) == std::string::npos, "threads: found the register", report);
  Check(report.find("Crashed in thread 6 from 82001000: ") != std::string::npos && report.find(" in 82A16A28<827E8EF0\n") != std::string::npos, "threads: missing the thread that crashed", report);
  Check(report.find("  thread 7 from 82000100: ") != std::string::npos && report.find(" in ?<827E8EF0\n") != std::string::npos, "threads: missing the other thread", report);
  std::printf("%s", report.substr(report.find("The graphics thread")).c_str());

  // What an exception says can be anything.
  const auto end_with = [&](const char* name, void (*raise)()) {
    std::set_terminate([] {
      char text[300];
      DescribeException(text, sizeof text);
      WriteLine(text, int(std::strlen(text)));
      WriteLine("\n", 1);
      WriteCalls();
      __builtin_trap();
    });
    return Crash(folder, name, [&] { OnThread([&] { [&]() noexcept { raise(); }(); }); });
  };
  for (const char* secret : kSecrets) {
    static std::string words;
    words = std::string("cannot open ") + secret;
    report = end_with("error", [] { throw PersonalError(words); });
    LookForSecrets("error", report);
    Check(report.find("CRASH an exception was not caught, of the kind ") != std::string::npos && report.find("PersonalError") != std::string::npos && report.find("Calls up to here:\n") != std::string::npos, "error: missing the kind", report);
    report = end_with("file", [] { throw std::filesystem::filesystem_error(words, words, std::make_error_code(std::errc::no_space_on_device)); });
    LookForSecrets("file", report);
    Check(report.find("error 28 of generic\n") != std::string::npos, "file: missing the number of the error", report);
  }
  report = end_with("none", [] { std::terminate(); });
  Check(report.find("CRASH the program ended itself without an exception\n") != std::string::npos, "none: missing the line", report);
  std::printf("%s crash report: %zu made-up names and numbers, %d found or missing\n", failures ? "FAIL" : "PASS", std::size(kSecrets) + secrets.size(), failures);
  return failures != 0;
}
