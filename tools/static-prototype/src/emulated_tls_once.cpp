// Only for the emulated TLS test. The system's libstdc++.a keeps std::call_once's two thread
// variables in native TLS, so code built with -femulated-tls cannot link to them. This replaces
// that part of the library with a copy built the same way as everything else.
#include <mutex>

namespace std {
__thread void* __once_callable;
__thread void (*__once_call)();
extern "C" void __once_proxy() {
  __once_call();
}
}  // namespace std
