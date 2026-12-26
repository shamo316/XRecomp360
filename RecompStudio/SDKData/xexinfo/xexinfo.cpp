// Describes Xbox 360 executables as JSON. Part of RecompStudio.
//
//   xexinfo list <folder or image>            the executables in a game source
//   xexinfo read <folder or image> <path>     one executable: identity, sections, imports and exports
//   xexinfo card <folder or image> <path>     the name and pictures that the console showed for the game
//
// Everything is read by the ReXGlue SDK's own loader and nothing is written. A file that the SDK cannot open is an
// error. The JSON goes to standard output and messages go to standard error.

#include <rex/filesystem/file_system_factory.h>
#include <rex/filesystem/stfs.h>
#include <rex/init.h>
#include <rex/kernel/export.h>
#include <rex/kernel/types/xex.h>
#include <rex/logging/logger.h>
#include <rex/version.h>

#include <CommonCrypto/CommonDigest.h>

#include <algorithm>
#include <array>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <format>
#include <fstream>
#include <map>
#include <set>
#include <span>
#include <stdexcept>
#include <string>
#include <vector>

namespace fs = std::filesystem;
using namespace rex::filesystem;
using namespace rex::kernel;
using rex::u16;
using rex::u32;
using rex::u8;

namespace {

[[noreturn]] void Fail(const std::string& message) { throw std::runtime_error(message); }

std::string Quoted(std::string_view text) {
  std::string out = "\"";
  for (const char c : text) {
    const auto byte = static_cast<unsigned char>(c);
    if (c == '"' || c == '\\') out += std::string("\\") + c;
    else if (byte < 0x20 || byte > 0x7E) out += std::format("\\u{:04x}", byte);
    else out += c;
  }
  return out + "\"";
}

std::string Hex(std::span<const u8> bytes) {
  std::string out;
  for (const u8 b : bytes) out += std::format("{:02x}", b);
  return out;
}

std::string SHA256(std::span<const u8> bytes) {
  std::array<u8, CC_SHA256_DIGEST_LENGTH> digest{};
  CC_SHA256(bytes.data(), static_cast<CC_LONG>(bytes.size()), digest.data());
  return Hex(digest);
}

struct Source {
  fs::path root;
  std::unique_ptr<IContainerImage> image;

  explicit Source(const fs::path& path) : root(path) {
    if (fs::is_directory(path)) return;
    auto opened = REX_FILES()->OpenContainer(path);
    if (!opened) Fail(opened.error().GetDescription());
    image = std::move(*opened);
  }

  std::vector<u8> Read(const std::string& path, size_t limit = SIZE_MAX) const {
    std::vector<u8> bytes;
    if (image) {
      const ContainerNode* node = image->Find(path);
      if (!node) Fail(path + " is not in the image");
      bytes.resize(std::min<size_t>(node->info.size, limit));
      for (size_t done = 0; done < bytes.size();) {
        const auto count = image->Read(*node, done, std::span(bytes).subspan(done));
        if (!count) Fail(count.error().GetDescription());
        if (*count == 0) Fail(path + " ends too early");
        done += *count;
      }
      return bytes;
    }
    std::ifstream file(root / path, std::ios::binary | std::ios::ate);
    if (!file) Fail((root / path).string() + " could not be opened");
    bytes.resize(std::min<size_t>(static_cast<size_t>(file.tellg()), limit));
    file.seekg(0);
    if (!file.read(reinterpret_cast<char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()))) Fail(path + " could not be read");
    return bytes;
  }

  /** Every file that starts with the magic of an XEX, with forward slashes in its path. */
  std::vector<std::pair<std::string, rex::u64>> Executables() const {
    std::vector<std::pair<std::string, rex::u64>> found;
    const auto check = [&](std::string path, rex::u64 size) {
      if (size < 4) return;
      const auto magic = Read(path, 4);
      if (std::memcmp(magic.data(), "XEX2", 4) != 0 && std::memcmp(magic.data(), "XEX1", 4) != 0) return;
      std::ranges::replace(path, '\\', '/');
      found.emplace_back(std::move(path), size);
    };
    if (image) {
      for (const ContainerNode& node : image->GetNodes()) {
        if (node.children.empty() && node.info.size > 0) check(image->GetNodePath(node), node.info.size);
      }
    } else {
      for (const auto& entry : fs::recursive_directory_iterator(root, fs::directory_options::skip_permission_denied)) {
        if (entry.is_regular_file()) check(fs::relative(entry.path(), root).string(), entry.file_size());
      }
    }
    std::ranges::sort(found);
    return found;
  }
};

/** Bounds checked access to the decoded image by guest address. */
struct Memory {
  std::vector<u8> bytes;
  u32 base = 0;

  const u8* At(rex::u64 address, rex::u64 size) const {
    if (address < base || address - base + size > bytes.size()) return nullptr;
    return bytes.data() + (address - base);
  }
  std::optional<u32> Big32(rex::u64 address) const {
    const u8* p = At(address, 4);
    return p ? std::optional<u32>(u32{p[0]} << 24 | u32{p[1]} << 16 | u32{p[2]} << 8 | p[3]) : std::nullopt;
  }
  std::optional<u32> Little(rex::u64 address, int size) const {
    const u8* p = At(address, static_cast<rex::u64>(size));
    if (!p) return std::nullopt;
    u32 value = 0;
    for (int i = 0; i < size; ++i) value |= u32{p[i]} << (8 * i);
    return value;
  }
  std::string Text(rex::u64 address) const {
    std::string text;
    for (; text.size() < 512; ++address) {
      const u8* p = At(address, 1);
      if (!p || *p == 0) break;
      text += static_cast<char>(*p);
    }
    return text;
  }
};

struct Export {
  u32 ordinal;
  std::string name;
  u32 address;
};

std::vector<Export> Exports(const IXEXImage& xex, const Memory& memory, std::vector<std::string>& warnings) {
  std::vector<Export> exports;
  if (const u32 table = xex.GetSecurity().export_table) {
    const auto image_base = memory.Big32(table + offsetof(XEXExportTable, image_base_address));
    const auto count = memory.Big32(table + offsetof(XEXExportTable, count));
    const auto first = memory.Big32(table + offsetof(XEXExportTable, base));
    if (!image_base || !count || !first || *count > 0x10000) {
      warnings.push_back("The export table is outside the image, so its exports are not listed.");
    } else {
      for (u32 i = 0; i < *count; ++i) {
        const auto offset = memory.Big32(table + offsetof(XEXExportTable, ordinal_offset) + rex::u64{4} * i);
        if (offset && *offset) exports.push_back({*first + i, "", *offset + (*image_base << 16)});
      }
    }
  }
  if (const auto* directory = xex.GetOptHeader<XEXOptDataDirectory>(kXEXHeaderExportsByName)) {
    const rex::u64 table = rex::u64{memory.base} + directory->offset;
    const auto field = [&](size_t offset) { return memory.Little(table + offset, 4); };
    const auto names = field(offsetof(X_IMAGE_EXPORT_DIRECTORY, NumberOfNames)), first = field(offsetof(X_IMAGE_EXPORT_DIRECTORY, Base));
    const auto functions = field(offsetof(X_IMAGE_EXPORT_DIRECTORY, AddressOfFunctions)), name_table = field(offsetof(X_IMAGE_EXPORT_DIRECTORY, AddressOfNames)),
               ordinals = field(offsetof(X_IMAGE_EXPORT_DIRECTORY, AddressOfNameOrdinals));
    if (!names || !first || !functions || !name_table || !ordinals || *names > 0x10000) {
      warnings.push_back("The table of named exports is outside the image, so the names are not listed.");
      return exports;
    }
    for (u32 i = 0; i < *names; ++i) {
      const auto name = memory.Little(table + *name_table + rex::u64{4} * i, 4), index = memory.Little(table + *ordinals + rex::u64{2} * i, 2);
      const auto address = index ? memory.Little(table + *functions + rex::u64{4} * *index, 4) : std::nullopt;
      if (!name || !address) continue;
      const u32 guest = memory.base + *address;
      const auto known = std::ranges::find(exports, guest, &Export::address);
      if (known != exports.end() && known->name.empty()) known->name = memory.Text(table + *name);
      else exports.push_back({*first + *index, memory.Text(table + *name), guest});
    }
  }
  return exports;
}

/**
 * The copies of the console's fiber functions in the game, by the names of ReXGlue's replacements. SwitchToFiber changes the stack and cannot be
 * recompiled. The functions share a record for each fiber, so either all that the game has are found, or none is used.
 */
std::map<std::string, u32> Fibers(const IXEXImage& xex, const Memory& memory, const PEInfo& pe, std::vector<std::string>& warnings) {
  std::map<std::string, u32> found;
  const auto word = [&](rex::u64 address) { return memory.Big32(address).value_or(0); };
  const auto target = [&](u32 address, u32 opcode) {  // of a branch: 0x48000000 for b and 0x48000001 for bl
    const u32 code = word(address);
    return (code & 0xFC000003) == opcode ? address + static_cast<u32>(static_cast<rex::i32>(code << 6) >> 6 & ~3) : 0;
  };
  std::vector<u32> code;
  for (const PESection& s : pe.sections) {
    if ((s.flags & (kPESectionMemoryExecute | kPESectionContainsCode)) == 0) continue;
    for (u32 at = memory.base + s.address & ~3u; at < memory.base + s.address + s.size; at += 4) code.push_back(at);
  }
  // Loads the record of the running fiber, and saves CR, LR, r1 and r14 there.
  constexpr std::array<u32, 6> kSwitch = {0x808D0100, 0x80A40164, 0x7CC00026, 0x7CE802A6, 0xF8250030, 0xF9C50098};
  std::vector<u32> bodies;
  for (const u32 at : code) {
    size_t same = 0;
    while (same < kSwitch.size() && word(at + 4 * same) == kSwitch[same]) ++same;
    if (same == kSwitch.size()) bodies.push_back(at);
  }
  if (bodies.empty()) return found;
  const u32 body = bodies.front();

  std::map<u16, u32> thunks;
  for (const XEXImportLibrary& library : xex.GetImports()) {
    if (ModuleFromName(library.name) != ModuleFromName("xboxkrnl.exe")) continue;
    for (const u32 record : library.records) {
      if (const u32 value = word(record); value >> 24 == 1) thunks[static_cast<u16>(value)] = record;
    }
  }
  const auto calls = [&](u32 at, const char* name) {
    const u32 to = target(at, 0x48000001);
    if (!to) return false;
    for (const auto& [ordinal, thunk] : thunks) {
      if (thunk != to) continue;
      const ExportEntry* entry = FindByOrdinal(*ModuleFromName("xboxkrnl.exe"), ordinal);
      return entry && std::string_view(entry->name) == name;
    }
    return false;
  };
  // Every one of the functions starts with mflr r12.
  const auto start = [&](u32 at) {
    for (u32 back = 0; back < 0x200; back += 4) {
      if (word(at - back) == 0x7D8802A6) return at - back;
      if (back && word(at - back) == 0x4E800020) break;
    }
    return u32{0};
  };
  std::map<std::string, std::vector<u32>> candidates;
  const auto add = [&](const char* name, u32 address) {
    auto& list = candidates[name];
    if (address && std::ranges::find(list, address) == list.end()) list.push_back(address);
  };
  for (const u32 at : code) {
    if (target(at, 0x48000000) == body && (word(at - 4) == 0x4E800020 || word(at - 4) == 0)) add("SwitchToFiber", at);
    if (calls(at, "MmCreateKernelStack")) {
      // CreateFiber stores the place where a new fiber starts, which is just in front of the body.
      const u32 first = start(at);
      for (u32 i = first; first && i < first + 0x200; i += 4) {
        const u32 high = word(i);
        if ((high & 0xFC1F0000) != 0x3C000000) continue;
        const u32 reg = high >> 21 & 31;
        for (u32 j = i + 4; j < i + 0x40; j += 4) {
          const u32 low = word(j);
          if (low >> 26 != 14 || (low >> 16 & 31) != reg) continue;
          const u32 value = (high << 16) + static_cast<u32>(static_cast<rex::i32>(static_cast<rex::i16>(low)));
          if (value < body && body - value <= 0x40) add("CreateFiber", first);
        }
      }
    }
    if (calls(at, "MmDeleteKernelStack")) {
      const u32 first = start(at);
      for (u32 i = first; first && i < at; i += 4) {
        if ((word(i) & 0xFC00FFFF) != 0x80000164) continue;
        add("DeleteFiber", first);
        for (u32 j = i; j < at; j += 4) {
          if (const u32 to = target(j, 0x48000001)) { add("ConvertFiberToThread", to); break; }
        }
        break;
      }
    }
    // Stores the new record of the thread, whose memory begins at 256(r13).
    if ((word(at) & 0xFFE0FFFF) == 0x90600164) {
      const u32 reg = word(at) >> 16 & 31, first = start(at);
      for (u32 i = first; first && i < at; i += 4) {
        if (word(i) == (0x800D0100 | reg << 21)) add("ConvertThreadToFiber", first);
      }
    }
  }
  if (candidates["SwitchToFiber"].empty()) add("SwitchToFiber", body);
  bool sure = bodies.size() == 1;
  for (const auto& [name, list] : candidates) sure &= list.size() <= 1;
  for (const char* name : {"SwitchToFiber", "CreateFiber", "ConvertThreadToFiber"}) sure &= candidates[name].size() == 1;
  if (!sure) {
    warnings.push_back(std::format("The game changes between fibers at 0x{:08X}, and not all functions for this were recognized. It stops when it uses them.", body));
    return found;
  }
  for (const auto& [name, list] : candidates) {
    if (!list.empty()) found[name] = list.front();
  }
  return found;
}

/**
 * Places that a pointer leads to and that look like the start of a small function, which `.pdata` does not list. ReXGlue knows most of them, because the
 * code calls them or their pointers are easy to find. It can take one for a part of the function in front of it, so the app compares this list with its functions.
 */
std::vector<u32> PointedCode(const Memory& memory, const PEInfo& pe) {
  constexpr u32 kReturn = 0x4E800020, kJump = 0x4E800420, kNothing = 0x60000000;
  const auto word = [&](rex::u64 address) { return memory.Big32(address).value_or(0); };
  const auto is_code = [](const PESection& s) { return (s.flags & (kPESectionMemoryExecute | kPESectionContainsCode)) != 0; };
  const auto in_code = [&](u32 address) {
    return address % 4 == 0 && std::ranges::any_of(pe.sections, [&](const PESection& s) { return is_code(s) && address >= memory.base + s.address && address - memory.base - s.address < s.size; });
  };
  std::map<u32, u32> listed;  // where a function of .pdata starts and ends
  for (const PESection& s : pe.sections) {
    if (std::string_view(s.name) != ".pdata") continue;
    for (u32 at = memory.base + s.address; at + 8 <= memory.base + s.address + s.size; at += 8) {
      if (const u32 start = word(at); in_code(start)) listed[start] = start + 4 * (word(at + 4) >> 8 & 0x3FFFFF);
    }
  }
  std::set<u32> found;
  const auto look = [&](u32 address, bool from_code) {
    if (!in_code(address)) return;
    const u32 first = word(address), before = word(rex::u64{address} - 4);
    if (first == 0 || in_code(first)) return;             // padding, or a table of places in the code
    if (from_code && before == kJump) return;             // the table of a switch lies behind its jump
    const auto next = listed.upper_bound(address);
    const u32 end = next == listed.begin() ? 0 : std::prev(next)->second;
    if (address < end) return;                            // in the middle of a function, such as a handler for exceptions
    const bool is_branch = before >> 26 == 18 && (before & 1) == 0;
    if (address == end || before == 0 || before == kReturn || before == kJump || before == kNothing || is_branch) found.insert(address);
  };
  for (const PESection& s : pe.sections) {
    const u32 start = memory.base + s.address & ~3u, end = memory.base + s.address + s.size;
    if (!is_code(s)) {
      if (const std::string_view name = s.name; name == ".pdata" || name == ".reloc" || name == ".idata") continue;
      for (u32 at = start; at < end; at += 4) look(word(at), false);
      continue;
    }
    std::array<std::pair<u32, u32>, 32> upper{};  // what lis put into each register, and where
    for (u32 at = start; at < end; at += 4) {
      const u32 code = word(at), to = code >> 21 & 31, from = code >> 16 & 31, low = code & 0xFFFF;
      const auto is_near = [&](u32 r) { return upper[r].second != 0 && at - upper[r].second <= 64; };
      if (code >> 26 == 15 && from == 0) upper[to] = {low << 16, at};
      else if (code >> 26 == 14 && is_near(from)) look(upper[from].first + static_cast<u32>(static_cast<rex::i16>(low)), true);  // addi
      else if (code >> 26 == 24 && is_near(to)) look(upper[to].first | low, true);                                              // ori
    }
  }
  return {found.begin(), found.end()};
}

/**
 * The game's setjmp and longjmp. A longjmp leaves several functions at once, which recompiled code cannot do with registers alone, so ReXGlue must know
 * both. They belong together: only a pair is given out. Both go through the same record, with f14 to f31 from its start and r13 to r31 from 152.
 */
std::map<std::string, u32> Jumps(const Memory& memory, const PEInfo& pe, std::vector<std::string>& warnings) {
  const auto word = [&](rex::u64 address) { return memory.Big32(address).value_or(0); };
  const auto registers = [&](u32 at, u32 record, u32 floats, u32 numbers) {
    for (u32 i = 0; i < 18; ++i) {
      if (word(at + 4 * i) != (floats | (14 + i) << 21 | record << 16 | 8 * i)) return false;
    }
    for (u32 i = 0; i < 19; ++i) {
      if (word(at + 72 + 4 * i) != (numbers | (13 + i) << 21 | record << 16 | (152 + 8 * i))) return false;
    }
    return true;
  };
  std::vector<u32> saves, loads;
  for (const PESection& s : pe.sections) {
    if ((s.flags & (kPESectionMemoryExecute | kPESectionContainsCode)) == 0) continue;
    for (u32 at = memory.base + s.address & ~3u; at < memory.base + s.address + s.size; at += 4) {
      const u32 first = word(at), record = first >> 16 & 31;
      if ((first & 0xFFE0FFFF) == 0xD9C00000 && registers(at, record, 0xD8000000, 0xF8000000)) {  // stfd f14,0(record)
        // In front are mflr r0 and mfcr r4, and in most games a jump to another setjmp if one was set: lis, lwz, cmpwi, mtctr, bnectr.
        u32 begin = at - 8;
        if (word(begin) != 0x7C0802A6 || word(begin + 4) != 0x7C800026 || record != 3) continue;
        if (word(begin - 4) == 0x4C820420 && word(begin - 8) == 0x7C0903A6 && word(begin - 12) == 0x2C000000 && word(begin - 16) >> 16 == 0x8004 && word(begin - 20) >> 16 == 0x3C80) begin -= 20;
        saves.push_back(begin);
      } else if ((first & 0xFFE0FFFF) == 0xC9C00000 && registers(at, record, 0xC8000000, 0xE8000000)) {  // lfd f14,0(record)
        for (u32 back = 4; back <= 0x80; back += 4) {
          if (word(at - back) == 0x4E800020) break;
          if (word(at - back) != 0x7C0802A6) continue;  // mflr r0
          loads.push_back(at - back);
          break;
        }
      }
    }
  }
  if (saves.size() == 1 && loads.size() == 1) return {{"longjmp", loads.front()}, {"setjmp", saves.front()}};
  if (!saves.empty() || !loads.empty()) warnings.push_back("The game has functions that jump out of several others at once, and they were not recognized with certainty. It can stop when it uses them.");
  return {};
}

std::string Join(const std::vector<std::string>& items) {
  std::string out = "[";
  for (const auto& item : items) out += (out.size() > 1 ? ",\n" : "") + item;
  return out + "]";
}

std::string VersionText(XEXVersion v) { return std::format("{}.{}.{}.{}", static_cast<u32>(v.major), static_cast<u32>(v.minor), static_cast<u32>(v.build), static_cast<u32>(v.qfe)); }

std::string Describe(const Source& source, const std::string& path) {
  const std::vector<u8> file = source.Read(path);
  auto parsed = REX_FILES()->ParseXEX(file);
  if (!parsed) Fail(parsed.error().GetDescription());
  const IXEXImage& xex = **parsed;
  if (xex.IsPatch()) Fail(path + " is a title update. It changes another executable and has no program of its own.");
  const XEXSecurityInfo& security = xex.GetSecurity();

  // Codegen uses the page descriptors for the size of the image.
  Memory memory;
  memory.base = xex.GetOptHeaderValue(kXEXHeaderImageBaseAddress).value_or(security.load_address);
  memory.bytes.resize(std::max(xex.GetImageSize(), security.image_size));
  if (auto decoded = (*parsed)->Decode(file, memory.bytes); !decoded) Fail(decoded.error().GetDescription());
  const auto pe = REX_FILES()->ParsePE(memory.bytes);
  if (!pe) Fail(pe.error().GetDescription());

  std::vector<std::string> warnings, sections, imports, exports;
  for (const PESection& s : pe->sections) {
    sections.push_back(std::format(R"({{"name":{},"address":{},"size":{},"executable":{},"writable":{}}})", Quoted(s.name), memory.base + s.address, s.size,
                                   (s.flags & (kPESectionMemoryExecute | kPESectionContainsCode)) != 0, (s.flags & kPESectionMemoryWrite) != 0));
  }
  for (const XEXImportLibrary& library : xex.GetImports()) {
    struct Item { u32 slot = 0, thunk = 0; };
    std::map<u16, Item> items;
    for (const u32 record : library.records) {
      const auto value = memory.Big32(record);
      if (!value) { warnings.push_back(std::format("An import record of {} at 0x{:08X} is outside the image.", library.name, record)); continue; }
      // The high byte is the kind of record: a slot that holds an address, or a thunk that the game calls.
      const u32 kind = *value >> 24;
      Item& item = items[static_cast<u16>(*value)];
      if (kind == 0) item.slot = record;
      else if (kind == 1) item.thunk = record;
      else warnings.push_back(std::format("An import record of {} at 0x{:08X} has the unknown kind {}.", library.name, record, kind));
    }
    const auto module = ModuleFromName(library.name);
    std::vector<std::string> rows;
    for (const auto& [ordinal, item] : items) {
      const ExportEntry* entry = module ? FindByOrdinal(*module, ordinal) : nullptr;
      rows.push_back(std::format(R"({{"ordinal":{},"name":{},"exported_by_sdk":{},"variable":{},"slot":{},"thunk":{}}})", ordinal, entry ? Quoted(entry->name) : "null", entry != nullptr,
                                 entry ? entry->type == ExportType::kVariable : item.thunk == 0, item.slot ? std::to_string(item.slot) : "null", item.thunk ? std::to_string(item.thunk) : "null"));
    }
    imports.push_back(std::format(R"({{"library":{},"version":{},"minimum_version":{},"is_kernel":{},"functions":{}}})", Quoted(library.name), Quoted(VersionText(library.version)),
                                  Quoted(VersionText(library.min_version)), module.has_value(), Join(rows)));
  }
  for (const Export& e : Exports(xex, memory, warnings)) {
    exports.push_back(std::format(R"({{"ordinal":{},"name":{},"address":{}}})", e.ordinal, e.name.empty() ? "null" : Quoted(e.name), e.address));
  }

  std::string fibers;
  for (const auto& [name, address] : Fibers(xex, memory, *pe, warnings)) fibers += std::format("{}{}:{}", fibers.empty() ? "" : ",", Quoted(name), address);

  // The app cuts a line that is too long.
  std::string pointed;
  int count = 0;
  for (const u32 address : PointedCode(memory, *pe)) pointed += std::format("{}{}{}", count ? "," : "", count % 100 == 99 ? "\n" : "", address), ++count;
  std::string jumps;
  for (const auto& [name, address] : Jumps(memory, *pe, warnings)) jumps += std::format("{}{}:{}", jumps.empty() ? "" : ",", Quoted(name), address);

  std::string identity = R"("title_id":null,"media_id":null,"version":null,"base_version":null)";
  if (const auto* info = xex.GetOptHeader<XEXOptExecutionInfo>(kXEXHeaderExecutionInfo)) {
    identity = std::format(R"("title_id":"{:08X}","media_id":"{:08X}","version":"{}","base_version":"{}","disc":{},"disc_count":{})", static_cast<u32>(info->title_id), static_cast<u32>(info->media_id),
                           VersionText(XEXVersion{static_cast<u32>(info->version_value)}), VersionText(XEXVersion{static_cast<u32>(info->base_version_value)}), static_cast<u32>(info->disc_number), static_cast<u32>(info->disc_count));
  }
  const auto* original = xex.GetOptHeader<XEXOptOriginalPEName>(kXEXHeaderOriginalPEName);
  const u32 flags = static_cast<u32>(static_cast<XEXModuleFlags>(xex.GetHeader().module_flags));
  std::vector<std::string> quoted;
  for (const auto& w : warnings) quoted.push_back(Quoted(w));
  const auto digest = std::span<const u8>(security.section_digest);
  const bool has_digest = std::ranges::any_of(digest, [](u8 b) { return b != 0; });
  return std::format(R"("path":{},"byte_count":{},"sha256":"{}",{},
"original_name":{},"is_title":{},"is_dll":{},"load_address":{},"image_size":{},"entry_point":{},"section_digest":{},
"sections":{},
"imports":{},
"exports":{},
"fiber_functions":{{{}}},
"jump_functions":{{{}}},
"pointed_code":[{}],
"warnings":{})", Quoted(path), file.size(), SHA256(file), identity, original ? Quoted(original->name) : "null", (flags & kXEXModuleTitle) != 0, (flags & kXEXModuleDLLModule) != 0, memory.base, xex.GetImageSize(),
                     xex.GetOptHeaderValue(kXEXHeaderEntryPoint).value_or(0), has_digest ? Quoted(Hex(digest)) : "null", Join(sections), Join(imports), Join(exports), fibers, jumps, pointed, Join(quoted));
}

/** Bytes in hex, as a list of strings. The app reads the output by lines, and cuts a line that is too long. */
std::string Lines(std::span<const u8> bytes) {
  std::vector<std::string> lines;
  for (size_t done = 0; done < bytes.size(); done += 4096) lines.push_back(Quoted(Hex(bytes.subspan(done, std::min<size_t>(4096, bytes.size() - done)))));
  return Join(lines);
}

/** The larger picture of a game that came out after the console's menus had changed. It is in a container of its own, which can only be opened in an unpacked game. */
std::string Picture(const Source& source) {
  const fs::path file = source.root / "nxeart";
  if (source.image || !fs::is_regular_file(file)) return "null";
  try {
    return Lines(Source(file).Read("nxeslot.jpg", 16 << 20));
  } catch (const std::exception&) {
    return "null";
  }
}

/** A game keeps its name and small picture in a resource that is named after its title ID. Not every executable has one. */
std::string Card(const Source& source, const std::string& path) {
  const std::vector<u8> file = source.Read(path);
  auto parsed = REX_FILES()->ParseXEX(file);
  if (!parsed) Fail(parsed.error().GetDescription());
  const IXEXImage& xex = **parsed;
  const std::string picture = R"("picture":)" + Picture(source), none = R"("title":null,"icon":null,)" + picture;
  const auto* info = xex.GetOptHeader<XEXOptExecutionInfo>(kXEXHeaderExecutionInfo);
  const auto* resources = xex.GetOptHeader<XEXOptResourceInfo>(kXEXHeaderResourceInfo);
  if (!info || !resources) return none;
  Memory memory;
  memory.base = xex.GetOptHeaderValue(kXEXHeaderImageBaseAddress).value_or(xex.GetSecurity().load_address);
  memory.bytes.resize(std::max(xex.GetImageSize(), xex.GetSecurity().image_size));
  if (auto decoded = (*parsed)->Decode(file, memory.bytes); !decoded) Fail(decoded.error().GetDescription());

  const std::string wanted = std::format("{:08X}", static_cast<u32>(info->title_id));
  const u32 bytes = resources->size, count = bytes < 4 ? 0 : (bytes - 4) / sizeof(XEXResource);
  for (u32 i = 0; i < count; ++i) {
    const XEXResource& resource = resources->resources[i];
    if (std::string_view(resource.name, 8) != wanted) continue;
    const u8* data = memory.At(static_cast<u32>(resource.address), static_cast<u32>(resource.size));
    const auto card = data ? REX_FILES()->OpenXDBF(data, static_cast<u32>(resource.size)) : nullptr;
    if (!card || !card->IsValid()) return none;
    const std::string title = card->GetTitle();
    const auto icon = card->GetIcon();
    // The text is UTF-8 and goes out in hex like the picture, so nothing in it can break the JSON.
    const auto text = std::span(reinterpret_cast<const u8*>(title.data()), title.size());
    return std::format(R"("title":{},"icon":{},{})", title.empty() ? "null" : Quoted(Hex(text)), icon ? Lines(std::span(icon.buffer, icon.size)) : "null", picture);
  }
  return none;
}

std::string Run(const std::vector<std::string>& args) {
  if (args.size() == 2 && args[0] == "list") {
    std::vector<std::string> rows;
    for (const auto& [path, size] : Source(args[1]).Executables()) rows.push_back(std::format(R"({{"path":{},"byte_count":{}}})", Quoted(path), size));
    return R"("executables":)" + Join(rows);
  }
  if (args.size() == 3 && args[0] == "read") return Describe(Source(args[1]), args[2]);
  if (args.size() == 3 && args[0] == "card") return Card(Source(args[1]), args[2]);
  Fail("usage: xexinfo list <folder or image> | xexinfo read <folder or image> <path> | xexinfo card <folder or image> <path>");
}

}  // namespace

int main(int argc, char** argv) {
  // The SDK writes its log lines to the console, which would mix with the JSON.
  if (auto quiet = REX_LOGGER().console.Set(false); !quiet) std::fprintf(stderr, "%s\n", quiet.error().GetDescription().c_str());
  if (auto started = rex::Init({.core_modules = {"rexfilesystem"}}); !started) {
    std::fprintf(stderr, "%s\n", started.error().GetDescription().c_str());
    return 2;
  }
  int code = 0;
  try {
    const std::string body = Run({argv + 1, argv + argc});
    std::printf("{\"format\":1,\"sdk_version\":\"%s\",\n%s}\n", REXGLUE_VERSION_STRING, body.c_str());
  } catch (const std::exception& error) {
    std::fprintf(stderr, "%s\n", error.what());
    code = 1;
  }
  rex::Shutdown();
  return code;
}
