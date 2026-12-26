// SPDX-License-Identifier: GPL-3.0-or-later
#include "saved_data_place.h"

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <condition_variable>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <thread>

#include "save_data.h"

extern "C" int sceUserServiceInitialize(void* options);

namespace {

constexpr uint32_t kTransactionSize = 0xC0000;  // what most games ask for
constexpr const char* kFile = "/saves.bin";

console::SaveName NameOf(int entry) {
  console::SaveName name{};
  std::snprintf(name.text, sizeof name.text, "SAVES%d", entry + 1);
  return name;
}

/// A linked function that the console does not have gets the address 0. Volatile, because the compiler takes an address for granted.
template <typename... Functions>
bool AreThere(Functions*... functions) {
  void* const volatile addresses[] = {reinterpret_cast<void*>(functions)...};
  return std::all_of(std::begin(addresses), std::end(addresses), [](void* const volatile& address) { return address != nullptr; });
}

/// Text for the console, cut between two characters.
void SetText(char (&text)[128], const std::string& from) {
  size_t size = std::min(from.size(), sizeof text - 1);
  while (size < from.size() && size > 0 && (static_cast<uint8_t>(from[size]) & 0xC0) == 0x80) --size;
  std::memset(text, 0, sizeof text);
  std::memcpy(text, from.data(), size);
}

}  // namespace

/// Belongs to both threads, and stays when the one that makes the calls never comes back.
struct SavedDataPlace::Shared {
  std::string title;
  SaveReport report;
  std::thread thread;
  std::mutex lock;
  std::condition_variable changed;
  std::function<void(Shared&)> work;
  bool busy = false, quit = false;
  std::atomic<int> progress = 0;
  std::atomic<const char*> step = "";
  std::atomic<bool> given_up = false;
  int user = -1;

  void Say(const char* format, ...) __attribute__((format(printf, 2, 3))) {
    char text[300];
    va_list list;
    va_start(list, format);
    std::vsnprintf(text, sizeof text, format, list);
    va_end(list);
    if (!given_up) report(text);
  }
  void Step(const char* name) { step = name, ++progress; }

  bool Start();
  SaveEntry Read(int entry, SaveBytes* body);
  bool Write(int entry, const SaveInfo& info, const SaveBytes& body);
  bool WriteOnce(int entry, const SaveInfo& info, const SaveBytes& body);
  void Delete(int entry);
};

// ---- The calls, on the thread of their own

bool SavedDataPlace::Shared::Start() {
  if (!AreThere(&sceUserServiceGetInitialUser, &sceSaveDataInitialize3, &sceSaveDataCreateTransactionResource, &sceSaveDataDeleteTransactionResource, &sceSaveDataMount3,
                &sceSaveDataPrepare, &sceSaveDataSetParam, &sceSaveDataCommit, &sceSaveDataUmount2, &sceSaveDataDelete)) {
    return Say("Saves: this console does not have all functions for saved data"), false;
  }
  Step("find the user");
  sceUserServiceInitialize(nullptr);  // refused when the controller's driver did it already
  if (const int error = sceUserServiceGetInitialUser(&user); error != 0) return Say("Saves: no user, 0x%08x", unsigned(error)), false;
  Step("start the saved data");
  if (const int error = sceSaveDataInitialize3(nullptr); error != 0) return Say("Saves: saved data does not start, 0x%08x", unsigned(error)), false;
  return true;
}

SaveEntry SavedDataPlace::Shared::Read(int entry, SaveBytes* body) {
  const console::SaveName name = NameOf(entry);
  console::SaveMount mount{};
  mount.user = user, mount.name = &name, mount.mode = console::kSaveRead;
  console::SaveMountResult place{};
  Step("open for reading");
  const auto error = static_cast<uint32_t>(sceSaveDataMount3(&mount, &place));
  if (error == console::kSaveMissing) return {SaveState::kMissing, {}};
  if (error != 0) return Say("Saves: saved data %d cannot be opened, 0x%08x", entry + 1, error), SaveEntry{};
  place.point.text[sizeof place.point.text - 1] = 0;
  Step("read");
  SaveEntry found = ReadCopy(std::string(place.point.text) + kFile, body, [this] { ++progress; });
  if (found.state == SaveState::kRefused) Say("Saves: saved data %d cannot be read, %s", entry + 1, std::strerror(errno));
  if (found.state == SaveState::kMissing) found.state = SaveState::kDamaged;  // made, but nothing was written
  if (found.state == SaveState::kDamaged) Say("Saves: saved data %d is damaged", entry + 1);
  Step("close after reading");
  if (const int end = sceSaveDataUmount2(0, &place.point); end != 0) Say("Saves: saved data %d is not closed, 0x%08x", entry + 1, unsigned(end));
  return found;
}

void SavedDataPlace::Shared::Delete(int entry) {
  const console::SaveName name = NameOf(entry);
  console::SaveDelete what{};
  what.user = user, what.name = &name;
  Step("delete");
  const auto error = static_cast<uint32_t>(sceSaveDataDelete(&what));
  if (error != 0 && error != console::kSaveMissing) Say("Saves: saved data %d is not deleted, 0x%08x", entry + 1, error);
}

/// The order that PS5 games use: open for reading, prepare for a transaction, write, commit. Seen working on a PS5. Without a transaction
/// the console refused to make an entry.
bool SavedDataPlace::Shared::WriteOnce(int entry, const SaveInfo& info, const SaveBytes& body) {
  Step("make a transaction");
  const int resource = sceSaveDataCreateTransactionResource(kTransactionSize);
  if (resource <= 0) return Say("Saves: no transaction, 0x%08x", unsigned(resource)), false;
  const console::SaveName name = NameOf(entry);
  console::SaveMount mount{};
  mount.user = user, mount.name = &name, mount.resource = resource;
  mount.mode = console::kSaveCreateIfMissing | console::kSaveRead;
  mount.blocks = std::clamp<uint64_t>(2 * (SizeOfCopy(body) / console::kSaveBlock + 1) + 64, 256, console::kSaveMostBlocks);  // room to grow
  console::SaveMountResult place{};
  const char* failed = "opened";
  Step("open for writing");
  int error = sceSaveDataMount3(&mount, &place);
  if (error == 0) {
    place.point.text[sizeof place.point.text - 1] = 0;
    const console::SaveTransaction prepared{resource, 0, {}};
    Step("prepare");
    failed = "prepared", error = sceSaveDataPrepare(&place.point, &prepared);
    if (error == 0) {
      // What the list of saved games shows. A copy without it is as good.
      Step("name");
      char text[128];
      SetText(text, title);
      const int titled = sceSaveDataSetParam(&place.point, console::kSaveTitle, text, sizeof text);
      SetText(text, "All saves of the game, copy " + std::to_string(entry % 2 + 1) + " of 2");
      const int subtitled = sceSaveDataSetParam(&place.point, console::kSaveSubTitle, text, sizeof text);
      if (titled != 0 || subtitled != 0) Say("Saves: saved data %d has no title, 0x%08x 0x%08x", entry + 1, unsigned(titled), unsigned(subtitled));
      Step("write");
      failed = "written";
      if (!WriteCopy(std::string(place.point.text) + kFile, info, body, [this] { ++progress; })) error = errno ? errno : EIO;
    }
    if (error == 0) {
      Step("commit");
      failed = "committed", error = sceSaveDataCommit(&prepared);
    }
    Step("close after writing");
    const int end = sceSaveDataUmount2(0, &place.point);
    if (error == 0 && end != 0) failed = "closed", error = end;
  }
  Step("end a transaction");
  sceSaveDataDeleteTransactionResource(resource);
  if (error != 0) Say("Saves: saved data %d is not %s, 0x%08x", entry + 1, failed, unsigned(error));
  return error == 0;
}

bool SavedDataPlace::Shared::Write(int entry, const SaveInfo& info, const SaveBytes& body) {
  // The entry may be damaged or too small for the saves by now. The other one of the pair has the last good copy, so this one can be made again.
  for (const bool again : {false, true}) {
    if (again) Delete(entry);
    if (!WriteOnce(entry, info, body)) continue;
    const SaveEntry found = Read(entry, nullptr);
    if (found.state == SaveState::kGood && found.info == info) return true;
    Say("Saves: saved data %d was not complete after writing", entry + 1);
  }
  return false;
}

// ---- Waiting for them

SavedDataPlace::SavedDataPlace(std::string title, SaveReport report) : shared_(std::make_shared<Shared>()) {
  shared_->title = std::move(title), shared_->report = std::move(report);
}

SavedDataPlace::~SavedDataPlace() {
  if (!shared_->thread.joinable()) return;
  if (stuck_) {
    shared_->thread.detach();
    return;
  }
  {
    const std::lock_guard guard(shared_->lock);
    shared_->quit = true;
  }
  shared_->changed.notify_all();
  shared_->thread.join();
}

/// False when the call did not return. Nothing in work may belong to the caller, because it can still be running then.
bool SavedDataPlace::Run(std::function<void(Shared&)> work) {
  if (stuck_) return false;
  std::unique_lock guard(shared_->lock);
  if (!shared_->thread.joinable()) {
    shared_->thread = std::thread([shared = shared_] {
      std::unique_lock inner(shared->lock);
      while (true) {
        shared->changed.wait(inner, [&] { return shared->busy || shared->quit; });
        if (!shared->busy) return;
        const auto todo = std::move(shared->work);
        inner.unlock();
        todo(*shared);
        inner.lock();
        shared->busy = false;
        shared->changed.notify_all();
      }
    });
  }
  shared_->work = std::move(work), shared_->busy = true;
  shared_->changed.notify_all();
  while (true) {
    const int before = shared_->progress;
    if (shared_->changed.wait_for(guard, std::chrono::milliseconds(patience_ms), [&] { return !shared_->busy; })) return true;
    if (shared_->progress != before) continue;
    stuck_ = true, shared_->given_up = true;
    shared_->report(std::string("Saves: the PS5 does not answer, so its saved data is not used any more. Step: ") + shared_->step.load());
    return false;
  }
}

bool SavedDataPlace::Open() {
  const auto good = std::make_shared<bool>(false);
  return Run([good](Shared& shared) { *good = shared.Start(); }) && *good;
}

SaveEntry SavedDataPlace::Read(int entry, SaveBytes* body) {
  struct Answer {
    SaveEntry found;
    SaveBytes body;
  };
  const auto answer = std::make_shared<Answer>();
  if (!Run([=](Shared& shared) { answer->found = shared.Read(entry, &answer->body); })) return {};
  if (body) *body = std::move(answer->body);
  return answer->found;
}

bool SavedDataPlace::Write(int entry, const SaveInfo& info, const std::shared_ptr<const SaveBytes>& body) {
  const auto good = std::make_shared<bool>(false);
  return Run([=](Shared& shared) { *good = shared.Write(entry, info, *body); }) && *good;
}
