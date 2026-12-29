// SPDX-License-Identifier: GPL-3.0-or-later
// Tests shader_copies.h: the list comes back after a new installation, a growing file is copied, and a list that ends every start is dropped.
#include "../app/shader_copies.h"

#include <cstdlib>
#include <iterator>

namespace fs = std::filesystem;
namespace {
fs::path root;
void Check(bool good, const char* what) {
  if (!good) std::printf("FAILED: %s\n", what), std::exit(1);
}
void Write(const fs::path& path, const std::string& text) {
  fs::create_directories(path.parent_path());
  std::ofstream(path, std::ios::binary) << text;
}
std::string Read(const fs::path& path) {
  std::ifstream file(path, std::ios::binary);
  return {std::istreambuf_iterator<char>(file), {}};
}
ShaderCopies Make() {
  return ShaderCopies(root / "used", root / "kept", 0x4D5307E6, [](const std::string&) {});
}
}  // namespace

int main() {
  root = fs::temp_directory_path() / "shader-copies-test";
  fs::remove_all(root);
  const fs::path used = root / "used/4D5307E6.xsh", kept = root / "kept/4D5307E6.xsh";
  {
    ShaderCopies copies = Make();
    copies.Begin();
    Check(!fs::exists(root / "used"), "a first start makes nothing up");
    Write(used, "one");
    Write(root / "used/4D5307E6.fbo.vk.xpso", std::string("a\0b", 3));
    Write(root / "used/FFFFFFFF.xsh", "another game");
    copies.Update();
    Check(!fs::exists(kept), "a growing list waits");
    copies.Update();
    Check(Read(kept) == "one" && Read(root / "kept/4D5307E6.fbo.vk.xpso") == std::string("a\0b", 3), "the list is copied");
    Check(!fs::exists(root / "kept/FFFFFFFF.xsh"), "only this game's list");
    Write(used, "one and two");
    copies.Update(true);
    Check(Read(kept) == "one and two", "the end copies at once");
  }
  fs::remove_all(root / "used");
  for (int i = 0; i < 3; ++i) {
    Make().Begin();
    Check(Read(used) == "one and two", "a new installation gets the list");
  }
  {
    ShaderCopies copies = Make();
    Check(!copies.IsLongStart(), "a short list is no long start");
    Write(root / "used/4D5307E6.fbo.vk.xpso", std::string(60'000, 'a'));
    Check(copies.IsLongStart(), "a long list without the driver's results is one");
    Write(root / "kept/4D5307E6.driver", "made of it");
    Check(!copies.IsLongStart(), "with them it is not");
  }
  Make().Begin();
  Check(!fs::exists(used) && !fs::exists(kept), "a list that ends every start is dropped");
  Check(!fs::exists(root / "kept/4D5307E6.driver"), "and what the driver made of it");
  Write(kept, "new");
  for (int i = 0; i < 5; ++i) {
    ShaderCopies copies = Make();
    copies.Begin();
    Check(Read(used) == "new", "good starts keep the list");
    copies.Update(true);
  }
  fs::remove_all(root);
  std::puts("Shader copies: passed");
}
