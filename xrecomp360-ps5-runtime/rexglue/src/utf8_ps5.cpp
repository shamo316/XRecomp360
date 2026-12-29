// SPDX-License-Identifier: GPL-3.0-or-later
// Part of PS5 RecompForge. Takes the place of a file of ReXGlue 0.15.0 (BSD-3-Clause) on the PS5 and keeps its interface.
// The console has no iconv, so this holds the table of code page 932, the Windows form of Shift JIS.
#include <rex/string/text.h>

#include <algorithm>
#include <memory>
#include <string>

#include "base/cp932_table_ps5.h"

namespace rex::string {

namespace {

void AppendUTF8(std::string& to, u32 c) {
  if (c < 0x80) {
    to.push_back(static_cast<char>(c));
  } else if (c < 0x800) {
    to.push_back(static_cast<char>(0xC0 | c >> 6));
    to.push_back(static_cast<char>(0x80 | (c & 0x3F)));
  } else {
    to.push_back(static_cast<char>(0xE0 | c >> 12));
    to.push_back(static_cast<char>(0x80 | (c >> 6 & 0x3F)));
    to.push_back(static_cast<char>(0x80 | (c & 0x3F)));
  }
}

/// Unicode to code page 932, for the characters with two bytes.
const u16* ReverseTable() {
  static const std::unique_ptr<const u16[]> table = [] {
    auto made = std::make_unique<u16[]>(0x10000);
    for (size_t i = 0; i < std::size(kCP932); ++i) {
      const u16 c = kCP932[i];
      if (c && !made[c]) {
        const size_t lead = i / kCP932Trails;
        made[c] = static_cast<u16>((lead < 0x1F ? 0x81 + lead : 0xE0 + lead - 0x1F) << 8 | (0x40 + i % kCP932Trails));
      }
    }
    for (const auto& [c, code] : kCP932Preferred) {
      made[c] = code;
    }
    return std::unique_ptr<const u16[]>(std::move(made));
  }();
  return table.get();
}

/// Reads one character. Returns its length, 0 for a wrong one.
size_t DecodeUTF8(std::string_view text, u32& c) {
  const auto at = [&](size_t i) { return static_cast<u8>(text[i]); };
  const u8 lead = at(0);
  if (lead < 0x80) {
    c = lead;
    return 1;
  }
  const size_t length = lead >= 0xF0 && lead <= 0xF4 ? 4 : lead >= 0xE0 && lead < 0xF0 ? 3 : lead >= 0xC2 && lead < 0xE0 ? 2 : 0;
  if (!length || length > text.size()) {
    return 0;
  }
  c = lead & (0xFF >> (length + 1));
  for (size_t i = 1; i < length; ++i) {
    if ((at(i) & 0xC0) != 0x80) {
      return 0;
    }
    c = c << 6 | (at(i) & 0x3F);
  }
  const bool too_long = (length == 3 && c < 0x800) || (length == 4 && c < 0x10000);
  return too_long || c > 0x10FFFF || (c >= 0xD800 && c < 0xE000) ? 0 : length;
}

size_t SkippedLength(u8 lead, size_t available) {
  size_t length = 1;
  if (lead >= 0xF0 && lead <= 0xF7) {
    length = 4;
  } else if (lead >= 0xE0) {
    length = lead <= 0xEF ? 3 : 1;
  } else if (lead >= 0xC0) {
    length = 2;
  }
  return std::min(length, available);
}

}  // namespace

std::string ShiftJISToUTF8(const std::string_view source) {
  std::string result;
  for (size_t i = 0; i < source.size(); ++i) {
    const u8 lead = static_cast<u8>(source[i]);
    if (lead < 0x80) {
      result.push_back(source[i]);
    } else if (lead >= 0xA1 && lead <= 0xDF) {
      AppendUTF8(result, 0xFF61u + lead - 0xA1);
    } else if (((lead >= 0x81 && lead <= 0x9F) || (lead >= 0xE0 && lead <= 0xFC)) && i + 1 < source.size()) {
      const u8 trail = static_cast<u8>(source[i + 1]);
      const size_t row = lead < 0xA0 ? lead - 0x81u : lead - 0xE0u + 0x1F;
      const u16 c = trail >= 0x40 && trail <= 0xFC ? kCP932[row * kCP932Trails + trail - 0x40] : 0;
      if (c) {
        AppendUTF8(result, c);
        ++i;
      }
    }
    // A wrong byte is left out, as on the other systems.
  }
  return result;
}

std::string UTF8ToShiftJIS(const std::string_view source) {
  std::string result;
  for (size_t i = 0; i < source.size();) {
    u32 c = 0;
    const size_t length = DecodeUTF8(source.substr(i), c);
    const u16 code = length && c >= 0x80 && c < 0x10000 ? ReverseTable()[c] : 0;
    if (length && c < 0x80) {
      result.push_back(static_cast<char>(c));
    } else if (length && c >= 0xFF61 && c <= 0xFF9F) {
      result.push_back(static_cast<char>(c - 0xFF61 + 0xA1));
    } else if (code) {
      if (code > 0xFF) {
        result.push_back(static_cast<char>(code >> 8));
      }
      result.push_back(static_cast<char>(code & 0xFF));
    } else {
      result.push_back('?');
    }
    i += length ? length : SkippedLength(static_cast<u8>(source[i]), source.size() - i);
  }
  return result;
}

}  // namespace rex::string
