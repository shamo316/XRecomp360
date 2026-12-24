// SPDX-License-Identifier: GPL-3.0-or-later
// Part of PS5 RecompForge. Takes the place of a file of ReXGlue 0.15.0 (BSD-3-Clause) on the PS5 and keeps its interface.
// Mapping a large file is reported to stop the console, so a "mapped" file is read into memory instead.
// That is too much for a whole disc image, which will need reads at the place that is asked for (milestone 5.5).
#include <rex/memory/virtual_memory.h>

#include <cerrno>
#include <memory>

#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#include <rex/logging/log_category.h>

namespace rex::memory {

namespace {

constexpr size_t kLargestFile = size_t{256} << 20;

class LoadedFile final : public MappedMemory {
 public:
  LoadedFile(void* data, size_t size, int file, off_t offset, Mode mode)
      : MappedMemory(data, size), file_(file), offset_(offset), mode_(mode) {}
  ~LoadedFile() override { Close(0); }

  void Close(u64 truncate_size) override {
    if (!data_) {
      return;
    }
    Flush();
    munmap(data_, GetSize());
    data_ = nullptr;
    if (truncate_size && ftruncate(file_, static_cast<off_t>(truncate_size)) != 0) {
      REXSYS_ERROR("A file could not be cut to its size ({})", errno);
    }
    close(file_);
  }

  void Flush() override {
    if (mode_ != Mode::kReadWrite) {
      return;
    }
    const u8* from = static_cast<const u8*>(data_);
    for (size_t done = 0; done < GetSize();) {
      const ssize_t count = pwrite(file_, from + done, GetSize() - done, offset_ + static_cast<off_t>(done));
      if (count <= 0) {
        REXSYS_ERROR("A changed file could not be written ({})", errno);
        return;
      }
      done += static_cast<size_t>(count);
    }
  }

 private:
  int file_;
  off_t offset_;
  Mode mode_;
};

}  // namespace

std::unique_ptr<MappedMemory> MappedMemory::Open(const std::filesystem::path& path, Mode mode, size_t offset,
                                                 size_t length) {
  const int file = open(path.c_str(), mode == Mode::kRead ? O_RDONLY : O_RDWR);
  if (file < 0) {
    return nullptr;
  }
  struct stat info{};
  if (fstat(file, &info) != 0 || offset > static_cast<size_t>(info.st_size)) {
    close(file);
    return nullptr;
  }
  if (!length) {
    length = static_cast<size_t>(info.st_size) - offset;
  }
  if (!length || length > kLargestFile) {
    if (length) {
      REXSYS_ERROR("'{}' is too large to read into memory ({} MB)", path.string(), length >> 20);
    }
    close(file);
    return nullptr;
  }
  void* data = mmap(nullptr, length, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (data == MAP_FAILED) {
    close(file);
    return nullptr;
  }
  for (size_t done = 0; done < length;) {
    const ssize_t count = pread(file, static_cast<u8*>(data) + done, length - done, static_cast<off_t>(offset + done));
    if (count < 0) {
      munmap(data, length);
      close(file);
      return nullptr;
    }
    if (count == 0) {
      break;  // A range past the end of the file reads as zeros, as the last page of a mapping does.
    }
    done += static_cast<size_t>(count);
  }
  return std::make_unique<LoadedFile>(data, length, file, static_cast<off_t>(offset), mode);
}

/// Only graphics traces use this. Not written for the PS5.
std::unique_ptr<ChunkedMappedMemoryWriter> ChunkedMappedMemoryWriter::Open(const std::filesystem::path& /*path*/,
                                                                           size_t /*chunk_size*/,
                                                                           bool /*low_address_space*/) {
  return nullptr;
}

}  // namespace rex::memory
