// SPDX-License-Identifier: GPL-3.0-or-later
// The installed program's side of small updates. It runs before the program's own constructors and before its first memory, so that a loaded
// program can have everything of which there is only one: fixed places in memory, thread keys, signals, the screen, the sound and the pads.
// So nothing here may take memory with malloc, use C++ or call another part of the program. ../tests/update_symbols.sh checks that.
// Whatever is wrong with an update, the installed program runs.
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "sha256.h"
#include "update.h"

#ifndef UPDATE_FOLDER
#error "Set UPDATE_FOLDER to the folder that holds a folder for each app"
#endif
#ifndef MARK_FOLDER
#error "Set MARK_FOLDER to a folder in which only this program writes"
#endif

struct ModuleInfo {  // as public notes on the console describe it
  uint64_t size;  // of this record
  char name[256];
  struct {
    uint64_t address;
    uint32_t size, protection;  // 1 read, 2 write, 4 run
  } segments[4];
  uint32_t count;
  uint8_t print[20];
};
_Static_assert(sizeof(struct ModuleInfo) == 0x160 && offsetof(struct ModuleInfo, segments) == 0x108 && offsetof(struct ModuleInfo, count) == 0x148, "ModuleInfo");
_Static_assert(sizeof(struct UpdateInfo) == 184 && sizeof(struct UpdateTable) == 64, "the form of the files");
// Weak: a function that the console does not have is 0 there.
__attribute__((weak)) int chmod(const char* path, mode_t mode);
int sceKernelLoadStartModule(const char* path, size_t size, const void* data, uint32_t flags, const void* option, int* result);
int sceKernelGetModuleInfo(int handle, struct ModuleInfo* info);
int sceKernelAvailableFlexibleMemorySize(size_t* size);

struct UpdateReport update_report;
const char *update_names_file = "/app0/names.bin", *update_settings_file;
void update_worked(void) {}

static int g_log = -1;
static char g_folder[128], g_names[160], g_settings[160], g_mark[160], g_note[168];
static const char* const kFiles[] = UPDATE_FILES;
static uint8_t g_buffer[1 << 20] __attribute__((aligned(64)));

static double Now(void) {
  struct timespec time;
  clock_gettime(CLOCK_MONOTONIC, &time);
  return (double)time.tv_sec + (double)time.tv_nsec / 1e9;
}

static void Log(const char* text, uint64_t number) {
  char line[256];
  const int length = snprintf(line, sizeof line, "%.200s: %llu (0x%llx)\n", text, (unsigned long long)number, (unsigned long long)number);
  if (g_log >= 0 && length > 0 && write(g_log, line, (size_t)length) == length) fsync(g_log);
}

static bool End(enum UpdateResult result, uint64_t code, const char* text) {
  update_report.result = result, update_report.code = (uint32_t)code;
  Log(text, code);
  return false;
}

/// A file of the update that info.bin names. Without a version it is a file next to its folder.
static void Path(char* path, size_t size, uint32_t version, const char* name) {
  if (version) snprintf(path, size, "%s/update-%u/%s", g_folder, version, name);
  else snprintf(path, size, "%s/%s", g_folder, name);
}

/// Nothing is written next to the update: whoever put it there may not let the game write, and the game's own files would be in the way there.
/// The second folder is only for a console that does not have the first one ready this early. Each start begins a new log. What matters is also in game.log.
static void OpenNotes(void) {
  const char* const folders[] = {MARK_FOLDER, UPDATE_FOLDER};
  for (int i = 0; i < 2 && g_log < 0; ++i) {
    snprintf(g_mark, sizeof g_mark, "%s/update-%.16s.log", folders[i], update_app_id);
    g_log = open(g_mark, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    snprintf(g_mark, sizeof g_mark, "%s/update-%.16s.tries", folders[i], update_app_id);
    snprintf(g_note, sizeof g_note, "%s/update-%.16s.started", folders[i], update_app_id);
  }
}

static bool ReadInfo(struct UpdateInfo* info) {
  char path[160];
  Path(path, sizeof path, 0, "info.bin");
  const int file = open(path, O_RDONLY);
  const int problem = file < 0 ? errno : 0;
  if (problem == ENOENT || problem == ENOTDIR) return false;  // the usual case, about which nothing is written
  OpenNotes();
  Log("---- A start. The installed build is", update_build);
  if (problem) return End(kUpdateNoFile, (uint64_t)problem, "Not used, info.bin cannot be opened");
  uint8_t more;
  const bool whole = read(file, info, sizeof *info) == (ssize_t)sizeof *info && read(file, &more, 1) == 0;
  close(file);
  if (!whole) return End(kUpdateBadInfo, 1, "Not used, info.bin has the wrong size");
  uint32_t check = 2166136261u;
  for (size_t i = 0; i < offsetof(struct UpdateInfo, check); ++i) check = (check ^ ((const uint8_t*)info)[i]) * 16777619u;
  if (memcmp(info->magic, "XRUPDATE", 8) != 0 || check != info->check) return End(kUpdateBadInfo, 2, "Not used, info.bin is damaged");
  if (info->format != kUpdateFormat) return End(kUpdateBadInfo, info->format, "Not used, info.bin has another format");
  if (memcmp(info->app_id, update_app_id, sizeof info->app_id) != 0) return End(kUpdateOtherApp, 0, "Not used, it is for another app");
  if (info->title_id != update_title_id) return End(kUpdateOtherGame, info->title_id, "Not used, it is for another game");
  if (info->game_check != update_game_check) return End(kUpdateOtherGame, 1, "Not used, it is for another version of the game");
  update_report.version = info->version;
  if (info->maker != update_maker) return End(kUpdateOtherMaker, info->maker, "Not used, another copy of XRecomp360 made it than the installed program");
  if (update_build < info->base) return End(kUpdateOtherBase, info->base, "Not used, it needs a newer installed program");
  if (info->version <= update_build) return End(kUpdateOlder, info->version, "Not used, it is not newer than the installed program");
  return true;
}

static bool CheckFile(int which, const struct UpdateFile* info, struct stat* found) {
  const double start = Now();
  char path[160];
  Path(path, sizeof path, update_report.version, kFiles[which]);
  update_report.file = (uint32_t)which;
  Log(kFiles[which], info->size);
  const int file = open(path, O_RDONLY);
  if (file < 0) return End(kUpdateNoFile, (uint64_t)errno, "Not used, this file cannot be opened");
  struct stat about;
  if (fstat(file, &about) != 0) return close(file), End(kUpdateNoFile, (uint64_t)errno, "Not used, this file cannot be looked at");
  *found = about, update_report.mode = about.st_mode & 07777;
  // While it is still copied it is too short, or it has its size already and the checksum is wrong. Neither counts as a try.
  if ((uint64_t)about.st_size != info->size) return close(file), End(kUpdateWrongSize, (uint64_t)about.st_size, "Not used, this file has the wrong size");
  struct Sha256 sha;
  Sha256Begin(&sha);
  for (uint64_t left = info->size; left;) {
    const size_t part = left < sizeof g_buffer ? (size_t)left : sizeof g_buffer;
    for (size_t have = 0; have < part;) {
      const ssize_t got = read(file, g_buffer + have, part - have);
      if (got <= 0) return close(file), End(kUpdateDamaged, got ? (uint64_t)errno : 0, "Not used, this file cannot be read");
      have += (size_t)got;
    }
    Sha256Add(&sha, g_buffer, part);
    left -= part;
  }
  close(file);
  uint8_t checksum[32];
  Sha256End(&sha, checksum);
  update_report.check_ms += (uint32_t)((Now() - start) * 1000);
  Log(sha.run == Sha256Fast ? "Milliseconds for the checksum, the fast way" : "Milliseconds for the checksum, the plain way", update_report.check_ms);
  if (memcmp(checksum, info->checksum, 32) != 0) return End(kUpdateDamaged, 1000, "Not used, this file is damaged or belongs to another update");
  return true;
}

/// The mark says which update was started and how often. It is there from before the update is loaded until it has shown pictures. A mark that was
/// left behind counts, and after UPDATE_TRIES of them the same file is not tried again. Another update, or the same one copied anew, begins at one.
/// The note next to it stays, and says which update was started last. When it names this one and the mark is gone, the update has shown its pictures, and
/// from then on it gets more tries.
struct Mark {
  uint8_t checksum[32];
  int64_t copied;  // when the file was written
  uint32_t tries, worked;  // "worked" is used only in the note
};
static bool ReadMark(const char* path, const struct Mark* mark, struct Mark* found) {
  const int file = open(path, O_RDONLY);
  if (file < 0) return false;
  const bool same = read(file, found, sizeof *found) == (ssize_t)sizeof *found && memcmp(found, mark, offsetof(struct Mark, tries)) == 0;
  close(file);
  return same;
}
/// The console refused the update in an orderly way. It did not run, so nothing may say that it did.
static void Forget(void) { unlink(g_note), unlink(g_mark); }
static bool SetMark(const struct UpdateInfo* info, const struct stat* about) {
  struct Mark found, mark = {.copied = (int64_t)about->st_mtime, .tries = 1};
  memcpy(mark.checksum, info->files[kUpdateProgram].checksum, sizeof mark.checksum);
  const bool marked = ReadMark(g_mark, &mark, &found);
  if (marked) mark.tries = found.tries + 1;
  const bool noted = ReadMark(g_note, &mark, &found), worked = noted && (found.worked || !marked);
  const uint32_t most = worked ? UPDATE_TRIES_WORKED : UPDATE_TRIES;
  update_report.tries = mark.tries;
  if (mark.tries > most) return End(kUpdateFailedBefore, most, "Not used, it did not get as far as its pictures. Times it was started");
  int file = open(g_mark, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (file < 0) return End(kUpdateNoMark, (uint64_t)errno, "Not used, the mark cannot be written");
  const bool written = write(file, &mark, sizeof mark) == (ssize_t)sizeof mark && fsync(file) == 0;
  if (close(file) != 0 || !written) return End(kUpdateNoMark, (uint64_t)errno, "Not used, the mark cannot be kept");
  Log("Which try this is", mark.tries), Log("How many there are", most);
  // Only after the mark is safe, because a note alone means that the update worked. Without a note there are fewer tries, and nothing else changes.
  if (!noted || found.worked != worked) {
    mark.worked = worked;
    file = open(g_note, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (file >= 0) {
      if (write(file, &mark, sizeof mark) == (ssize_t)sizeof mark) fsync(file);
      close(file);
    }
  }
  return true;
}

static bool Inside(const struct ModuleInfo* info, uint64_t address, uint64_t size, uint32_t right) {
  for (uint32_t i = 0; i < info->count && i < 4; ++i) {
    const uint64_t start = info->segments[i].address, room = info->segments[i].size;
    if ((info->segments[i].protection & right) && address >= start && size <= room && address - start <= room - size) return true;
  }
  return false;
}

/// The console does not look up the names of an app's own module, so its table is found by its first words. The code cannot be read.
static const struct UpdateTable* FindTable(const struct ModuleInfo* info) {
  for (uint32_t s = 0; s < info->count && s < 4; ++s) {
    if (!(info->segments[s].protection & 1)) continue;
    const uint64_t end = info->segments[s].address + info->segments[s].size;
    for (uint64_t at = (info->segments[s].address + 15) & ~UINT64_C(15); at + sizeof(struct UpdateTable) <= end; at += 16) {
      const struct UpdateTable* table = (const struct UpdateTable*)at;
      if (table->magic[0] == UPDATE_MAGIC_0 && table->magic[1] == UPDATE_MAGIC_1 && table->format == kUpdateFormat && Inside(info, (uint64_t)table->start, 1, 4)) return table;
    }
  }
  return NULL;
}

extern __attribute__((weak, visibility("hidden"))) const struct UpdateImport update_imports[], update_imports_end[];
static int IsMissingToo(const char* name) {
  for (const volatile struct UpdateImport* one = update_imports; one != update_imports_end; ++one) {
    if (strcmp(one->name, name) == 0) return one->place == NULL;
  }
  return 0;
}

static uint64_t FreeMemory(void) {
  size_t size = 0;
  return sceKernelAvailableFlexibleMemorySize(&size) == 0 ? size : 0;
}

/// The console only loads a file that may be run. An FTP program can have left that out. The game may change only a file that it owns, so this can fail,
/// and then the console decides. What the file has afterwards is what counts.
static void Allow(const char* path) {
  Log("Permissions of the file, 511 is everything", update_report.mode);
  if (update_report.mode == 0777) return;
  int (*volatile change)(const char*, mode_t) = chmod;
  const int problem = !change ? ENOSYS : change(path, 0777) != 0 ? errno : 0;
  const int file = open(path, O_RDONLY);
  struct stat about;
  if (file >= 0 && fstat(file, &about) == 0) update_report.mode = about.st_mode & 07777;
  if (file >= 0) close(file);
  if (problem) Log("The game could not change them, error", (uint64_t)problem);
  else Log("The game changed them to", update_report.mode);
  if (!(update_report.mode & 1)) Log("The console may refuse the file, because it has no permission to run. Set its permissions to 777. Now they are", update_report.mode);
}

static void CheckForUpdate(int argc, char** argv) {
  char path[160];
  static struct UpdateInfo info;
  static struct ModuleInfo module;
  snprintf(g_folder, sizeof g_folder, "%s/%.16s", UPDATE_FOLDER, update_app_id);
  if (!ReadInfo(&info)) return;
  Path(g_names, sizeof g_names, info.version, kFiles[kUpdateNames]), Path(g_settings, sizeof g_settings, info.version, kFiles[kUpdateSettings]);
  Log("There is an update with build", info.version);
  Path(path, sizeof path, info.version, kFiles[kUpdateProgram]);
  struct stat about = {0};
  // The program is the last one, because it takes longest and the mark goes by it.
  for (int i = 2; i >= 0; --i) if (!CheckFile(i, &info.files[i], &about)) return;
  if (!SetMark(&info, &about)) return;
  Allow(path);
  update_report.memory_before = FreeMemory();
  int answer = 0;
  const double start = Now();
  const int handle = sceKernelLoadStartModule(path, 0, NULL, 0, NULL, &answer);
  update_report.load_ms = (uint32_t)((Now() - start) * 1000), update_report.memory_after = FreeMemory();
  Log("Milliseconds for loading", update_report.load_ms);
  Log("Free memory before", update_report.memory_before), Log("Free memory after", update_report.memory_after);
  // From here on, an update that is not used was refused in an orderly way. It is no crash, so the mark goes.
  if (handle < 0) {
    const bool allowed = (uint32_t)handle != UPDATE_NOT_PERMITTED || (update_report.mode & 1);
    Forget(), End(kUpdateRefused, (uint32_t)handle, allowed ? "Not used, the console does not load it" : "Not used, the file has no permission to run. Set the permissions of update.prx to 777");
    return;
  }
  module.size = sizeof module;
  const int asked = sceKernelGetModuleInfo(handle, &module);
  for (uint32_t i = 0; asked == 0 && i < module.count && i < 4; ++i) {
    const uint64_t from = module.segments[i].address, to = from + module.segments[i].size;
    Log("A part lies at", from), Log("  and has bytes", module.segments[i].size);
    // The graphics driver and our own memory (../../graphics/src/app_ps5.c) have fixed places in here. Guest memory looks for a free one.
    if (from < UINT64_C(0x8000000000) && to > UINT64_C(0x4000000000)) { Forget(), End(kUpdateWrongPlace, i, "Not used, it lies where the program needs the memory"); return; }
  }
  const struct UpdateTable* table = asked == 0 ? FindTable(&module) : NULL;
  if (!table) { Forget(), End(kUpdateNoTable, (uint32_t)asked, "Not used, its start was not found"); return; }
  update_report.result = kUpdateRuns, update_report.code = 0;
  Log("It starts, at", (uint64_t)table->start);
  const struct UpdateHost host = {sizeof host, kUpdateFormat, argc, argv, g_names, g_settings, g_mark, &update_report, Log, IsMissingToo};
  const int missing = table->start(&host);
  Forget(), End(kUpdateNoImports, (uint32_t)missing, "Not used, functions of the console are missing");
}

static void CheckAndClose(int argc, char** argv) {
  CheckForUpdate(argc, argv);
  if (g_log >= 0) close(g_log);
  g_log = -1;
}

#ifdef __PROSPERO__
// The start of the program stays as it is. This one only keeps what it is given, and then _start runs the function below before any constructor.
static __attribute__((used)) void* g_parameters;
__attribute__((naked, used)) void update_entry(void);
__attribute__((naked, used)) void update_entry(void) { __asm__("movq %rdi, g_parameters(%rip)\n\tjmp _start"); }
static void Before(void) { CheckAndClose(*(const int*)g_parameters, (char**)((uint8_t*)g_parameters + 8)); }
__attribute__((used, section(".preinit_array"))) static void (*const g_before)(void) = Before;
#else
__attribute__((constructor(101))) static void Before(int argc, char** argv) { CheckAndClose(argc, argv); }
#endif
