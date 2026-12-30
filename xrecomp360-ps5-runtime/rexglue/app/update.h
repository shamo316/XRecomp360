// SPDX-License-Identifier: GPL-3.0-or-later
// Small updates: the installed program looks for a newer whole program on the console's storage and hands over to it before it has set up
// anything itself. update_start.c is the installed program's side, update_module.c the side of the program that was loaded.
#pragma once
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// <updates>/<app id>/info.bin says which update runs, and its files are in the folder update-<version> next to it. So a newer update can be copied
/// completely while the one before stays as it is, even while the game runs. info.bin goes last: with it the console changes to the new one.
struct UpdateInfo {
  char magic[8];  // XRUPDATE
  uint32_t format, title_id;  // of the Xbox 360 game
  char app_id[16];
  uint64_t game_check;  // the first bytes of the SHA-256 of default.xex
  uint32_t maker;  // of the copy of XRecomp360 that made the installed program, because only that one knows what is in the package
  uint32_t base, version;  // build numbers: the oldest installed program that it fits, and its own
  uint32_t reserved0;
  struct UpdateFile {
    uint64_t size;
    uint8_t checksum[32];  // SHA-256
  } files[3];  // in the order of kUpdateProgram and so on
  uint32_t reserved1, check;  // FNV-1a of everything before
};
/// The files of an update. All of them must be there and right, so that half of an update, or parts of two, are never used.
enum { kUpdateProgram, kUpdateSettings, kUpdateNames };
#define UPDATE_FILES {"update.prx", "settings.txt", "names.bin"}
/// Installed programs of this format stay on consoles for years. Give another number only to what they must refuse.
enum { kUpdateFormat = 3 };
/// So often an update is started that never got as far as its pictures. Somebody may just have closed the game early.
#ifndef UPDATE_TRIES
#define UPDATE_TRIES 2
#endif
/// The same for an update that has shown its pictures at some start before. Then it was most likely closed early, and is no broken one.
#ifndef UPDATE_TRIES_WORKED
#define UPDATE_TRIES_WORKED 6
#endif

/// What became of the update at this start.
enum UpdateResult {
  kUpdateNone,          // there is none
  kUpdateBadInfo,       // info.bin is damaged or of another format
  kUpdateOtherApp,
  kUpdateOtherGame,
  kUpdateOtherBase,     // the installed program is too old for it
  kUpdateOlder,         // it is not newer than the installed program
  kUpdateNoFile,
  kUpdateWrongSize,
  kUpdateDamaged,
  kUpdateFailedBefore,  // the mark of an earlier try is still there
  kUpdateNoMark,        // the mark could not be written, so a crash would not be noticed
  kUpdateRefused,       // by the console
  kUpdateNoTable,
  kUpdateNoImports,     // a function of the console is missing
  kUpdateRuns,
  kUpdateWrongPlace,    // the console put it where a program needs the memory
  kUpdateOtherMaker,    // another copy of XRecomp360 made it than the installed program
};
/// The console's answer to a file that its permissions do not let it run, as `code` with kUpdateRefused.
#define UPDATE_NOT_PERMITTED 0x8002000du
struct UpdateReport {
  uint32_t result, code;  // code: an errno, the console's number, or how many functions are missing
  uint32_t version, tries;  // the update's number, and which try this one is
  uint32_t file;  // the one that is wrong, for the results about files
  uint32_t mode;  // of the file update.prx, because the console may ask for certain ones
  uint32_t check_ms, load_ms;
  uint64_t memory_before, memory_after;  // free for programs, in bytes
};
extern struct UpdateReport update_report;

/// What the loaded program gets.
struct UpdateHost {
  uint32_t size, format;
  int argc;
  char** argv;
  const char* names_file;  // the functions' names of the loaded program, for a crash report
  const char* settings_file;
  const char* mark_file;
  const struct UpdateReport* report;
  void (*log)(const char* text, uint64_t number);
  int (*is_missing_too)(const char* name);  // whether the installed program did not get this function either
};
/// Every function that a program gets from the console, with its name. ../tools/imports.py writes it.
struct UpdateImport {
  const char* name;
  const void* place;
};
/// Comes back only if the program cannot run, with the number of functions that are missing.
typedef int (*UpdateStart)(const struct UpdateHost* host);

/// The names of the running program's functions: see place_names.h.
extern const char* update_names_file;
/// The settings of the update that runs. NULL in the installed program, whose settings lie next to the game.
extern const char* update_settings_file;
/// Call when pictures were shown for some seconds. From then on the update counts as good. Does nothing in the installed program.
void update_worked(void);

/// The running program's own build, from build_number.c.
extern const uint32_t update_build;
extern const uint32_t update_title_id;
extern const uint64_t update_game_check;
extern const uint32_t update_maker;
extern const char update_app_id[16];

#ifdef __cplusplus
}
#endif

#define UPDATE_MAGIC_0 UINT64_C(0x3055363353505258)  // the two halves are never next to each other in the installed program
#define UPDATE_MAGIC_1 UINT64_C(0x31454c4241544d45)
struct UpdateTable {
  uint64_t magic[2];
  uint32_t format, reserved0;
  UpdateStart start;
  uint64_t reserved[4];
};
