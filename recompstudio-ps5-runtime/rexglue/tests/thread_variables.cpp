// SPDX-License-Identifier: GPL-3.0-or-later
// Tests src/thread_variables_ps5.cpp on Linux. Build both with -femulated-tls.
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <memory>
#include <thread>
#include <vector>
#include <pthread.h>

std::atomic<int> living, seen, late, wrong;
struct Counted { Counted() { ++living; } ~Counted() { --living; } };
thread_local std::unique_ptr<Counted> t_first, t_second;
thread_local int t_number = 7;
struct alignas(64) Wide { char bytes[64]; };
thread_local Wide t_wide;
struct UsesNumber { ~UsesNumber() { seen += t_number; } };
thread_local UsesNumber t_uses;
const auto first_thread = std::this_thread::get_id();
struct AtExit { ~AtExit() { if (std::this_thread::get_id() == first_thread) std::puts("the first thread's variable was destroyed too"); } };
thread_local AtExit t_exit;
pthread_key_t other;

int main() {
  // A key of someone else that uses a thread variable when the thread ends.
  pthread_key_create(&other, [](void*) { late += t_number; });
  [[maybe_unused]] volatile auto* exit_use = &t_exit;
  for (int round = 0; round < 200; ++round) {
    std::vector<std::thread> threads;
    for (int i = 0; i < 16; ++i) threads.emplace_back([i] {
      t_first = std::make_unique<Counted>();
      t_second = std::make_unique<Counted>();
      if (t_number != 7 || reinterpret_cast<uintptr_t>(&t_wide) % 64) ++wrong;
      t_number = 8;
      [[maybe_unused]] volatile auto* use = &t_uses;
      pthread_setspecific(other, &other);
      for (int k = 0; k < 64; ++k) t_wide.bytes[k] = char(i);
      std::this_thread::yield();
      for (int k = 0; k < 64; ++k) if (t_wide.bytes[k] != char(i)) ++wrong;
    });
    for (auto& thread : threads) thread.join();
  }
  const bool good = living == 0 && seen == 3200 * 8 && late == 3200 * 8 && wrong == 0 && t_number == 7;
  std::printf("thread variables %s: %d living, %d and %d of 25600, %d wrong\n", good ? "PASS" : "FAIL", living.load(), seen.load(), late.load(), wrong.load());
  return good ? 0 : 1;
}
