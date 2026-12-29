// SPDX-License-Identifier: GPL-3.0-or-later
// Keeps a copy of ReXGlue's list of shaders outside the app's folder, which the console removes together with the game. ReXGlue makes all
// shaders of that list before the game starts, so that no picture has to wait for them. Without the copy, each new installation of a game
// would begin with an empty list and stutter again at every place.
#pragma once
#include <chrono>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <functional>
#include <string>
#include <vector>

class ShaderCopies {
 public:
  using Report = std::function<void(const std::string&)>;

  /// used holds the list that ReXGlue reads and writes, kept the copy. The names of the files begin with the title id.
  ShaderCopies(std::filesystem::path used, std::filesystem::path kept, uint32_t title, Report report) : used_(std::move(used)), kept_(std::move(kept)), report_(std::move(report)) {
    char name[16];
    std::snprintf(name, sizeof name, "%08X.", title);
    title_ = name;
  }

  /// Before the game starts. A list with which the game ended soon after three starts in a row is not used again.
  void Begin() {
    std::error_code error;
    std::filesystem::create_directories(kept_, error);
    const std::filesystem::path mark = kept_ / (title_ + "starting");
    int starts = 0;
    std::ifstream(mark) >> starts;
    if (starts >= 3) {
      for (const auto& folder : {used_, kept_}) {
        for (const auto& path : Files(folder)) std::filesystem::remove(path, error);
      }
      std::filesystem::remove(kept_ / (title_ + "driver"), error);  // what the driver made of the list, written by ReXGlue
      std::filesystem::remove(mark, error);
      report_("Shaders: the last starts with the list from before did not get far, so it begins new");
      return;
    }
    if (Files(used_).empty()) {
      const auto files = Files(kept_);
      if (files.empty()) return;
      std::filesystem::create_directories(used_, error);
      bool good = true;
      for (const auto& path : files) good = Copy(path, used_ / path.filename()) && good;
      report_(good ? "Shaders: took the list from before, the game makes them before it starts" : "Shaders: the list from before could not be read");
    }
    if (!Files(used_).empty()) std::ofstream(mark) << starts + 1, marked_ = true;
  }

  /// After Begin(), true if the driver has to make many shaders anew, so that this start takes much longer than the next ones.
  bool IsLongStart() const {
    std::error_code error;
    if (std::filesystem::exists(kept_ / (title_ + "driver"), error)) return false;
    uintmax_t size = 0;
    for (const auto& path : Files(used_)) {
      const uintmax_t part = path.extension() == ".xpso" ? std::filesystem::file_size(path, error) : 0;
      size += error ? 0 : part;
    }
    return size > 50'000;  // about 700, which take ten seconds and more
  }

  /// Every few seconds, and at the end with now. Copies the list when it has grown and then stayed the same between two calls.
  void Update(bool now = false) {
    std::error_code error;
    if (marked_ && (now || std::chrono::steady_clock::now() - start_ > std::chrono::seconds(30))) {
      std::filesystem::remove(kept_ / (title_ + "starting"), error);
      marked_ = false;
    }
    const auto files = Files(used_);
    uintmax_t size = 0;
    for (const auto& path : files) {
      const uintmax_t part = std::filesystem::file_size(path, error);
      size += error ? 0 : part;
    }
    const bool is_quiet = size == seen_;
    seen_ = size;
    if (size == copied_ || !(is_quiet || now)) return;
    bool good = true;
    for (const auto& path : files) good = Copy(path, kept_ / path.filename()) && good;
    if (!good && !told_) report_("Shaders: the list could not be copied out of the app's folder"), told_ = true;
    copied_ = size;
  }

 private:
  std::vector<std::filesystem::path> Files(const std::filesystem::path& folder) const {
    std::vector<std::filesystem::path> files;
    std::error_code error;
    for (std::filesystem::directory_iterator it(folder, error), end; !error && it != end; it.increment(error)) {
      const std::string name = it->path().filename().string();
      if (name.starts_with(title_) && (name.ends_with(".xsh") || name.ends_with(".xpso"))) files.push_back(it->path());
    }
    return files;
  }

  /// The copy gets its name only when it is complete.
  static bool Copy(const std::filesystem::path& from, const std::filesystem::path& to) {
    const std::filesystem::path part = to.string() + ".part";
    {
      std::ifstream in(from, std::ios::binary);
      std::ofstream out(part, std::ios::binary | std::ios::trunc);
      if (!in || !out) return false;
      if (in.peek() != std::ifstream::traits_type::eof()) out << in.rdbuf();
      if (!in || !out.flush()) return false;
    }
    std::error_code error;
    std::filesystem::permissions(part, std::filesystem::perms(0666), error);  // for the same game with another app id
    std::filesystem::rename(part, to, error);
    return !error;
  }

  std::filesystem::path used_, kept_;
  std::string title_;
  Report report_;
  std::chrono::steady_clock::time_point start_ = std::chrono::steady_clock::now();
  uintmax_t seen_ = 0, copied_ = 0;
  bool marked_ = false, told_ = false;
};
