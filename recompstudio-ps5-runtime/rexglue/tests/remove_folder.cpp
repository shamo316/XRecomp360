// SPDX-License-Identifier: GPL-3.0-or-later
// Tests src/remove_folder_ps5.cpp on a Mac or on Linux.
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <string>
#include <system_error>

#include <sys/stat.h>
#include <unistd.h>

namespace fs = std::filesystem;
extern "C" std::uintmax_t __wrap__ZNSt3__14__fs10filesystem12__remove_allERKNS1_4pathEPNS_10error_codeE(const fs::path& path, std::error_code* error);
static std::uintmax_t RemoveAll(const fs::path& path, std::error_code* error) { return __wrap__ZNSt3__14__fs10filesystem12__remove_allERKNS1_4pathEPNS_10error_codeE(path, error); }

#ifdef __linux__
// The console could refuse this call, so removing must work without it.
extern "C" int lstat(const char*, struct stat*) noexcept { return errno = EPERM, -1; }
#endif

static int failed;
static void Check(bool good, const char* what) {
  if (!good) std::printf("FAIL %s\n", what), ++failed;
}

int main() {
  std::error_code error = std::make_error_code(std::errc::io_error);
  const fs::path root = fs::temp_directory_path() / ("remove_folder_" + std::to_string(getpid()));
  const fs::path save = root / "save.sav";
  Check(RemoveAll(save, &error) == 0 && !error, "nothing at the path");
  fs::create_directories(save / "inner/empty");
  for (int i = 0; i < 700; ++i) std::ofstream(save / "inner" / std::to_string(i)) << i;
  std::ofstream(save / "save.sav") << "save";
  std::ofstream(root / "other") << "stays";
  fs::create_symlink(root / "other", save / "link");
  fs::create_directory_symlink(root, save / "folder link");
  Check(RemoveAll(save, &error) == 706 && !error, "a folder with 700 files, a folder, a file and two links");
  Check(!fs::exists(save) && fs::file_size(root / "other") == 5, "only that folder is gone, and what a link names stays");
  Check(fs::create_directories(save), "the folder can be made again");
  Check(RemoveAll(root / "other", &error) == 1 && !error && !fs::exists(root / "other"), "a file");
  std::ofstream(save / "locked") << "x";
  if (geteuid() != 0) {
    fs::permissions(save, fs::perms::owner_read | fs::perms::owner_exec);
    Check(RemoveAll(save, &error) == static_cast<std::uintmax_t>(-1) && error == std::errc::permission_denied, "a folder that refuses changes");
    bool thrown = false;
    try { RemoveAll(save, nullptr); } catch (const fs::filesystem_error& e) { thrown = e.path1() == save; }
    Check(thrown && fs::exists(save / "locked"), "the same without an error code");
    fs::permissions(save, fs::perms::owner_all);
  }
  Check(RemoveAll(root, nullptr) == 3 && !fs::exists(root), "the rest");
  std::printf("remove folder: %s\n", failed ? "FAILED" : "all right");
  return failed != 0;
}
