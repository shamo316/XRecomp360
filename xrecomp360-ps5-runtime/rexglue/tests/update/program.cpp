// SPDX-License-Identifier: GPL-3.0-or-later
// A tiny program for run.sh, once as the installed one and, with LOADED, as an update. It says who runs and in which order things began.
#include "../../app/update.h"
#include <cstdio>
#include <cstring>
#include <stdexcept>
#include <string>
#include <thread>
#ifdef LOADED
#define WHO "update"
#else
#define WHO "installed"
#endif
std::string& Order() { static std::string order; return order; }
struct Says { explicit Says(const char* what) { Order() += what; } };
__attribute__((init_priority(200))) Says second("b");
__attribute__((init_priority(150))) Says first("a");
Says third("c");
thread_local int per_thread = 5;
int main(int argc, char** argv) {
  std::string caught;
  try { throw std::runtime_error("x"); } catch (const std::exception& error) { caught = error.what(); }
  int other = 0;
  std::thread([&] { other = ++per_thread; }).join();
  std::printf("%s build %u, answer %u code %x, order %s, exception %s, thread variable %d %d, %s\n", WHO, update_build, update_report.result, update_report.code, Order().c_str(), caught.c_str(), per_thread, other,
              argc > 1 ? argv[1] : "no words");
  if (std::FILE* file = update_settings_file ? std::fopen(update_settings_file, "r") : nullptr) {
    char line[100] = "";
    while (std::fgets(line, sizeof line, file)) {}
    std::printf("settings %s", line);
    std::fclose(file);
  } else {
    std::puts("settings of the package");
  }
  if (argc > 1 && !std::strcmp(argv[1], "works")) update_worked();
  if (argc > 1 && !std::strcmp(argv[1], "crash") && update_build > 5) {
    std::fflush(stdout);
    *static_cast<volatile int*>(nullptr) = 1;
  }
  std::atexit([] { std::printf("%s ends\n", WHO); });
}
