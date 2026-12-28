// The converter needs zlib only to read a compressed program, and it is never given one here. Such a file is refused.
#pragma once
using uInt = unsigned int;
using uLong = unsigned long;
using Bytef = unsigned char;
struct z_stream {
  const Bytef* next_in;
  uInt avail_in;
  uLong total_in;
  Bytef* next_out;
  uInt avail_out;
  uLong total_out;
};
constexpr int Z_OK = 0, Z_STREAM_END = 1, Z_FINISH = 4, MAX_WBITS = 15;
inline int inflateInit2(z_stream*, int) { return -2; }
inline int inflate(z_stream*, int) { return -2; }
inline int inflateEnd(z_stream*) { return 0; }
