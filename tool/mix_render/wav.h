// Minimal WAV reader/writer for the host tools: PCM 16/24/32 and float 32/64 in, stereo
// float out of the reader (mono is duplicated), float32 or PCM16 out of the writer.
#pragma once

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

namespace wav {

struct Data {
  int sampleRate = 0;
  std::vector<float> samples;  // interleaved stereo
  int64_t frames() const { return static_cast<int64_t>(samples.size() / 2); }
};

inline uint32_t rd32(const unsigned char* p) {
  return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
         (static_cast<uint32_t>(p[2]) << 16) | (static_cast<uint32_t>(p[3]) << 24);
}
inline uint16_t rd16(const unsigned char* p) {
  return static_cast<uint16_t>(p[0] | (p[1] << 8));
}

inline bool read(const std::string& path, Data* out, std::string* err) {
  std::FILE* f = std::fopen(path.c_str(), "rb");
  if (f == nullptr) {
    *err = "cannot open " + path;
    return false;
  }
  std::vector<unsigned char> buf;
  unsigned char chunk[65536];
  size_t n;
  while ((n = std::fread(chunk, 1, sizeof chunk, f)) > 0) buf.insert(buf.end(), chunk, chunk + n);
  std::fclose(f);

  if (buf.size() < 12 || std::memcmp(buf.data(), "RIFF", 4) != 0 || std::memcmp(buf.data() + 8, "WAVE", 4) != 0) {
    *err = path + ": not a RIFF/WAVE file";
    return false;
  }
  int format = 0, channels = 0, bits = 0;
  uint32_t rate = 0;
  const unsigned char* data = nullptr;
  size_t dataBytes = 0;
  size_t pos = 12;
  while (pos + 8 <= buf.size()) {
    const unsigned char* h = buf.data() + pos;
    size_t size = rd32(h + 4);
    const unsigned char* body = h + 8;
    if (pos + 8 + size > buf.size()) size = buf.size() - pos - 8;  // truncated file: use what is there
    if (std::memcmp(h, "fmt ", 4) == 0 && size >= 16) {
      format = rd16(body);
      channels = rd16(body + 2);
      rate = rd32(body + 4);
      bits = rd16(body + 14);
      if (format == 0xFFFE && size >= 26) format = rd16(body + 24);  // extensible: sub-format
    } else if (std::memcmp(h, "data", 4) == 0) {
      data = body;
      dataBytes = size;
      break;
    }
    pos += 8 + size + (size & 1);
  }
  if (data == nullptr || channels < 1 || channels > 2 || rate == 0) {
    *err = path + ": unsupported or missing fmt/data (need 1-2 channels)";
    return false;
  }
  const int bytes = bits / 8;
  const bool isFloat = format == 3;
  if (!((format == 1 && (bits == 16 || bits == 24 || bits == 32)) || (isFloat && (bits == 32 || bits == 64)))) {
    *err = path + ": unsupported sample format";
    return false;
  }
  const size_t frames = dataBytes / (static_cast<size_t>(bytes) * static_cast<size_t>(channels));
  out->sampleRate = static_cast<int>(rate);
  out->samples.assign(frames * 2, 0.0f);
  for (size_t i = 0; i < frames; ++i) {
    float v[2] = {0, 0};
    for (int c = 0; c < channels; ++c) {
      const unsigned char* p = data + (i * static_cast<size_t>(channels) + static_cast<size_t>(c)) * static_cast<size_t>(bytes);
      float s;
      if (isFloat && bits == 32) {
        uint32_t u = rd32(p);
        std::memcpy(&s, &u, 4);
      } else if (isFloat) {
        uint64_t u = static_cast<uint64_t>(rd32(p)) | (static_cast<uint64_t>(rd32(p + 4)) << 32);
        double d;
        std::memcpy(&d, &u, 8);
        s = static_cast<float>(d);
      } else if (bits == 16) {
        s = static_cast<float>(static_cast<int16_t>(rd16(p))) / 32768.0f;
      } else if (bits == 24) {
        int32_t x = static_cast<int32_t>(p[0] | (p[1] << 8) | (p[2] << 16));
        if (x & 0x800000) x -= 0x1000000;
        s = static_cast<float>(x) / 8388608.0f;
      } else {
        s = static_cast<float>(static_cast<int32_t>(rd32(p))) / 2147483648.0f;
      }
      v[c] = s;
    }
    if (channels == 1) v[1] = v[0];
    out->samples[2 * i] = v[0];
    out->samples[2 * i + 1] = v[1];
  }
  return true;
}

inline void put32(std::vector<unsigned char>& b, uint32_t v) {
  for (int i = 0; i < 4; ++i) b.push_back(static_cast<unsigned char>((v >> (8 * i)) & 0xFF));
}
inline void put16(std::vector<unsigned char>& b, uint16_t v) {
  b.push_back(static_cast<unsigned char>(v & 0xFF));
  b.push_back(static_cast<unsigned char>(v >> 8));
}

// `pcm16` writes 16-bit PCM (rounded, clipped); otherwise IEEE float32.
inline bool write(const std::string& path, const float* stereo, int64_t frames, int sampleRate, bool pcm16,
                  std::string* err) {
  const int bytes = pcm16 ? 2 : 4;
  const uint32_t dataBytes = static_cast<uint32_t>(frames * 2 * bytes);
  std::vector<unsigned char> b;
  b.reserve(44 + dataBytes);
  b.insert(b.end(), {'R', 'I', 'F', 'F'});
  put32(b, 36 + dataBytes);
  b.insert(b.end(), {'W', 'A', 'V', 'E', 'f', 'm', 't', ' '});
  put32(b, 16);
  put16(b, pcm16 ? 1 : 3);
  put16(b, 2);
  put32(b, static_cast<uint32_t>(sampleRate));
  put32(b, static_cast<uint32_t>(sampleRate * 2 * bytes));
  put16(b, static_cast<uint16_t>(2 * bytes));
  put16(b, static_cast<uint16_t>(bytes * 8));
  b.insert(b.end(), {'d', 'a', 't', 'a'});
  put32(b, dataBytes);
  for (int64_t i = 0; i < frames * 2; ++i) {
    if (pcm16) {
      double v = std::floor(static_cast<double>(stereo[i]) * 32768.0 + 0.5);
      if (v > 32767) v = 32767;
      if (v < -32768) v = -32768;
      put16(b, static_cast<uint16_t>(static_cast<int16_t>(v)));
    } else {
      uint32_t u;
      std::memcpy(&u, &stereo[i], 4);
      put32(b, u);
    }
  }
  std::FILE* f = std::fopen(path.c_str(), "wb");
  if (f == nullptr) {
    *err = "cannot create " + path;
    return false;
  }
  const size_t w = std::fwrite(b.data(), 1, b.size(), f);
  std::fclose(f);
  if (w != b.size()) {
    *err = "short write to " + path;
    return false;
  }
  return true;
}

}  // namespace wav
