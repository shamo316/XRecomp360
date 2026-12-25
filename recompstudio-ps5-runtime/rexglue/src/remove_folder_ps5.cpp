// SPDX-License-Identifier: GPL-3.0-or-later
// Part of PS5 RecompForge. Removes a folder with everything in it.
//
// The C++ library does this with openat and unlinkat, which an app on the console does not have, so std::filesystem::remove_all
// never removed anything there. A game that deletes its old save before it writes the new one could then save only once. build.sh
// puts this in place of the library's function (--wrap), and it uses the calls with a whole path.
#include <cerrno>
#include <cstdint>
#include <filesystem>
#include <system_error>
#include <vector>

#include <unistd.h>

namespace {

namespace fs = std::filesystem;
constexpr std::uintmax_t kFailed = static_cast<std::uintmax_t>(-1);

/// Returns how many files and folders were removed, 0 if there is nothing at the path. It does not ask what is at the path,
/// because that takes one more call (lstat) that the console could refuse: unlink never removes a folder, and rmdir only an empty one.
std::uintmax_t Remove(const fs::path& path, std::error_code& error) {
  if (unlink(path.c_str()) == 0) return 1;
  if (errno == ENOENT) return 0;
  const std::error_code unlink_error(errno, std::generic_category());
  if (rmdir(path.c_str()) == 0) return 1;
  if (errno == ENOENT) return 0;
  if (errno == ENOTDIR) return error = unlink_error, 0;
  std::uintmax_t count = 0;
  std::vector<fs::path> entries;  // read to the end first, because removing changes what is being listed
  for (fs::directory_iterator it(path, error), end; !error && it != end; it.increment(error)) entries.push_back(it->path());
  for (const fs::path& entry : entries) {
    if (error) break;
    count += Remove(entry, error);
  }
  if (error) return count;
  if (rmdir(path.c_str()) == 0) return count + 1;
  if (errno != ENOENT) error = std::error_code(errno, std::generic_category());
  return count;
}

}  // namespace

/// std::filesystem::__remove_all(const path&, error_code*) of the C++ library.
extern "C" std::uintmax_t __wrap__ZNSt3__14__fs10filesystem12__remove_allERKNS1_4pathEPNS_10error_codeE(const fs::path& path, std::error_code* error) {
  std::error_code found;
  const std::uintmax_t count = Remove(path, found);
  if (error) *error = found;
  if (!found) return count;
  if (!error) throw fs::filesystem_error("remove_all", path, found);
  return kFailed;
}
