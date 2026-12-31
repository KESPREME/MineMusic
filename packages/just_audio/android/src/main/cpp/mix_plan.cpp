#include "mix_plan.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <utility>

namespace minemix {

namespace {

// ---- a tiny JSON reader (objects, arrays, strings, numbers, true/false/null) ----------
// Plans are <= ~4 KB and parsed once off the audio thread, so a plain DOM is fine.

struct JVal {
  enum class T { kNull, kBool, kNum, kStr, kArr, kObj } t = T::kNull;
  bool b = false;
  double n = 0;
  std::string s;
  std::vector<JVal> a;
  std::vector<std::pair<std::string, JVal>> o;

  const JVal* get(const char* key) const {
    for (const auto& kv : o) {
      if (kv.first == key) return &kv.second;
    }
    return nullptr;
  }
};

class JParser {
 public:
  explicit JParser(const std::string& text) : p_(text.c_str()), end_(text.c_str() + text.size()) {}

  bool parse(JVal* out, std::string* err) {
    skipWs();
    if (!value(out, 0)) {
      *err = err_;
      return false;
    }
    skipWs();
    if (p_ != end_) {
      *err = "json: trailing characters";
      return false;
    }
    return true;
  }

 private:
  const char* p_;
  const char* end_;
  std::string err_;

  bool fail(const char* msg) {
    if (err_.empty()) err_ = std::string("json: ") + msg;
    return false;
  }

  void skipWs() {
    while (p_ < end_ && (*p_ == ' ' || *p_ == '\t' || *p_ == '\n' || *p_ == '\r')) ++p_;
  }

  bool literal(const char* word) {
    const size_t n = std::strlen(word);
    if (static_cast<size_t>(end_ - p_) < n || std::strncmp(p_, word, n) != 0) {
      return fail("bad literal");
    }
    p_ += n;
    return true;
  }

  bool value(JVal* v, int depth) {
    if (depth > 12) return fail("nesting too deep");
    if (p_ >= end_) return fail("unexpected end");
    switch (*p_) {
      case '{': return object(v, depth);
      case '[': return array(v, depth);
      case '"': v->t = JVal::T::kStr; return string(&v->s);
      case 't': v->t = JVal::T::kBool; v->b = true; return literal("true");
      case 'f': v->t = JVal::T::kBool; v->b = false; return literal("false");
      case 'n': v->t = JVal::T::kNull; return literal("null");
      default: return number(v);
    }
  }

  bool number(JVal* v) {
    char* e = nullptr;
    const double d = std::strtod(p_, &e);
    if (e == p_ || e > end_) return fail("bad number");
    if (!std::isfinite(d)) return fail("non-finite number");
    p_ = e;
    v->t = JVal::T::kNum;
    v->n = d;
    return true;
  }

  bool string(std::string* out) {
    ++p_;  // opening quote
    out->clear();
    while (p_ < end_ && *p_ != '"') {
      if (*p_ == '\\') {
        ++p_;
        if (p_ >= end_) return fail("bad escape");
        switch (*p_) {
          case '"': out->push_back('"'); break;
          case '\\': out->push_back('\\'); break;
          case '/': out->push_back('/'); break;
          case 'b': out->push_back('\b'); break;
          case 'f': out->push_back('\f'); break;
          case 'n': out->push_back('\n'); break;
          case 'r': out->push_back('\r'); break;
          case 't': out->push_back('\t'); break;
          case 'u': {
            if (end_ - p_ < 5) return fail("bad \\u escape");
            unsigned code = 0;
            for (int i = 1; i <= 4; ++i) {
              const char c = p_[i];
              code <<= 4;
              if (c >= '0' && c <= '9') code |= static_cast<unsigned>(c - '0');
              else if (c >= 'a' && c <= 'f') code |= static_cast<unsigned>(c - 'a' + 10);
              else if (c >= 'A' && c <= 'F') code |= static_cast<unsigned>(c - 'A' + 10);
              else return fail("bad \\u escape");
            }
            p_ += 4;
            // UTF-8 encode (surrogate pairs are not recombined: ids and paths are ASCII
            // or BMP in practice; a lone surrogate is encoded as is).
            if (code < 0x80) {
              out->push_back(static_cast<char>(code));
            } else if (code < 0x800) {
              out->push_back(static_cast<char>(0xC0 | (code >> 6)));
              out->push_back(static_cast<char>(0x80 | (code & 0x3F)));
            } else {
              out->push_back(static_cast<char>(0xE0 | (code >> 12)));
              out->push_back(static_cast<char>(0x80 | ((code >> 6) & 0x3F)));
              out->push_back(static_cast<char>(0x80 | (code & 0x3F)));
            }
            break;
          }
          default: return fail("bad escape");
        }
        ++p_;
      } else {
        out->push_back(*p_++);
      }
    }
    if (p_ >= end_) return fail("unterminated string");
    ++p_;  // closing quote
    return true;
  }

  bool array(JVal* v, int depth) {
    ++p_;
    v->t = JVal::T::kArr;
    skipWs();
    if (p_ < end_ && *p_ == ']') { ++p_; return true; }
    for (;;) {
      v->a.emplace_back();
      skipWs();
      if (!value(&v->a.back(), depth + 1)) return false;
      skipWs();
      if (p_ >= end_) return fail("unterminated array");
      if (*p_ == ',') { ++p_; continue; }
      if (*p_ == ']') { ++p_; return true; }
      return fail("expected , or ] in array");
    }
  }

  bool object(JVal* v, int depth) {
    ++p_;
    v->t = JVal::T::kObj;
    skipWs();
    if (p_ < end_ && *p_ == '}') { ++p_; return true; }
    for (;;) {
      skipWs();
      if (p_ >= end_ || *p_ != '"') return fail("expected object key");
      std::string key;
      if (!string(&key)) return false;
      skipWs();
      if (p_ >= end_ || *p_ != ':') return fail("expected :");
      ++p_;
      skipWs();
      v->o.emplace_back(std::move(key), JVal());
      if (!value(&v->o.back().second, depth + 1)) return false;
      skipWs();
      if (p_ >= end_) return fail("unterminated object");
      if (*p_ == ',') { ++p_; continue; }
      if (*p_ == '}') { ++p_; return true; }
      return fail("expected , or } in object");
    }
  }
};

// ---- plan <- JSON ---------------------------------------------------------------------

bool readNumber(const JVal& obj, const char* key, double* out, bool required, std::string* err) {
  const JVal* v = obj.get(key);
  if (v == nullptr || v->t == JVal::T::kNull) {
    if (required) { *err = std::string("plan: missing ") + key; return false; }
    return true;
  }
  if (v->t != JVal::T::kNum) { *err = std::string("plan: ") + key + " is not a number"; return false; }
  *out = v->n;
  return true;
}

bool readString(const JVal& obj, const char* key, std::string* out, std::string* err) {
  const JVal* v = obj.get(key);
  if (v == nullptr || v->t == JVal::T::kNull) return true;
  if (v->t != JVal::T::kStr) { *err = std::string("plan: ") + key + " is not a string"; return false; }
  *out = v->s;
  return true;
}

bool readEnvelope(const JVal& env, const char* key, Envelope* out, std::string* err) {
  const JVal* v = env.get(key);
  if (v == nullptr || v->t == JVal::T::kNull) return true;
  if (v->t != JVal::T::kArr) { *err = std::string("plan: env.") + key + " is not an array"; return false; }
  out->pts.clear();
  for (const JVal& p : v->a) {
    if (p.t != JVal::T::kArr || p.a.size() < 2 || p.a[0].t != JVal::T::kNum ||
        p.a[1].t != JVal::T::kNum) {
      *err = std::string("plan: env.") + key + " point is not [tMs, value, curve]";
      return false;
    }
    EnvPoint pt;
    pt.tMs = p.a[0].n;
    pt.value = p.a[1].n;
    if (p.a.size() >= 3) {
      if (p.a[2].t != JVal::T::kStr) { *err = std::string("plan: env.") + key + " curve is not a string"; return false; }
      if (p.a[2].s == "linear") pt.curve = Curve::kLinear;
      else if (p.a[2].s == "exp") pt.curve = Curve::kExp;
      else { *err = std::string("plan: env.") + key + " has unknown curve '" + p.a[2].s + "'"; return false; }
    }
    out->pts.push_back(pt);
  }
  return true;
}

bool inRange(double v, double lo, double hi) { return v >= lo && v <= hi; }

bool validateEnvelope(const Envelope& e, const char* name, double lo, double hi, std::string* err) {
  char buf[160];
  if (static_cast<int>(e.pts.size()) > kMaxEnvelopePoints) {
    std::snprintf(buf, sizeof buf, "plan: %s has %d points (max %d)", name,
                  static_cast<int>(e.pts.size()), kMaxEnvelopePoints);
    *err = buf;
    return false;
  }
  for (size_t i = 0; i < e.pts.size(); ++i) {
    const EnvPoint& p = e.pts[i];
    if (!std::isfinite(p.tMs) || !std::isfinite(p.value)) {
      std::snprintf(buf, sizeof buf, "plan: %s[%d] is not finite", name, static_cast<int>(i));
      *err = buf;
      return false;
    }
    if (!inRange(p.tMs, 0, 600000)) {
      std::snprintf(buf, sizeof buf, "plan: %s[%d] time %.1f ms outside 0..600000", name, static_cast<int>(i), p.tMs);
      *err = buf;
      return false;
    }
    if (!inRange(p.value, lo, hi)) {
      std::snprintf(buf, sizeof buf, "plan: %s[%d] value %.4f outside %.2f..%.2f", name, static_cast<int>(i), p.value, lo, hi);
      *err = buf;
      return false;
    }
    if (i > 0) {
      if (!(p.tMs > e.pts[i - 1].tMs)) {
        std::snprintf(buf, sizeof buf, "plan: %s times are not strictly increasing at %d", name, static_cast<int>(i));
        *err = buf;
        return false;
      }
      if (p.curve == Curve::kExp && !(p.value > 0 && e.pts[i - 1].value > 0)) {
        std::snprintf(buf, sizeof buf, "plan: %s[%d] exp curve needs both values > 0", name, static_cast<int>(i));
        *err = buf;
        return false;
      }
    }
  }
  return true;
}

}  // namespace

bool parsePlanJson(const std::string& json, MixPlanData* out, std::string* error) {
  std::string scratch;
  std::string& err = error != nullptr ? *error : scratch;
  err.clear();
  JVal root;
  if (!JParser(json).parse(&root, &err)) return false;
  if (root.t != JVal::T::kObj) { err = "plan: not an object"; return false; }

  MixPlanData plan;
  std::string typeStr;
  if (!readString(root, "type", &typeStr, &err)) return false;
  if (typeStr.size() != 1 || typeStr[0] == '\0' || std::strchr("GBFSX", typeStr[0]) == nullptr) {
    err = "plan: type must be one of G, B, F, S, X";
    return false;
  }
  plan.type = static_cast<MixType>(typeStr[0]);
  if (!readString(root, "id", &plan.id, &err) || !readString(root, "outId", &plan.outId, &err) ||
      !readString(root, "inId", &plan.inId, &err) || !readString(root, "inFile", &plan.inFile, &err)) {
    return false;
  }
  if (!readNumber(root, "takeoverMs", &plan.takeoverMs, true, &err) ||
      !readNumber(root, "cueMs", &plan.cueMs, true, &err) ||
      !readNumber(root, "levelDb", &plan.levelDb, false, &err) ||
      !readNumber(root, "limiterCeilingDb", &plan.limiterCeilingDb, false, &err) ||
      !readNumber(root, "handoffMs", &plan.handoffMs, false, &err) ||
      !readNumber(root, "echoMs", &plan.echoMs, false, &err) ||
      !readNumber(root, "echoFeedback", &plan.echoFeedback, false, &err)) {
    return false;
  }
  const JVal* outEnd = root.get("outEndMs");
  if (outEnd != nullptr && outEnd->t == JVal::T::kNum) {
    plan.hasOutEnd = true;
    plan.outEndMs = outEnd->n;
  }

  const JVal* env = root.get("env");
  if (env != nullptr && env->t == JVal::T::kObj) {
    if (!readEnvelope(*env, "outGain", &plan.outGain, &err) ||
        !readEnvelope(*env, "inGain", &plan.inGain, &err) ||
        !readEnvelope(*env, "outLowDb", &plan.outLowDb, &err) ||
        !readEnvelope(*env, "inLowDb", &plan.inLowDb, &err) ||
        !readEnvelope(*env, "outLpHz", &plan.outLpHz, &err) ||
        !readEnvelope(*env, "outHpHz", &plan.outHpHz, &err) ||
        !readEnvelope(*env, "inHpHz", &plan.inHpHz, &err) ||
        !readEnvelope(*env, "inRate", &plan.inRate, &err) ||
        !readEnvelope(*env, "outMidDb", &plan.outMidDb, &err) ||
        !readEnvelope(*env, "inMidDb", &plan.inMidDb, &err) ||
        !readEnvelope(*env, "outHighDb", &plan.outHighDb, &err) ||
        !readEnvelope(*env, "inHighDb", &plan.inHighDb, &err) ||
        !readEnvelope(*env, "outRate", &plan.outRate, &err) ||
        !readEnvelope(*env, "outEcho", &plan.outEcho, &err) ||
        !readEnvelope(*env, "outWidth", &plan.outWidth, &err)) {
      return false;
    }
  } else if (env != nullptr && env->t != JVal::T::kNull) {
    err = "plan: env is not an object";
    return false;
  }

  if (!validatePlan(plan, &err)) return false;
  *out = std::move(plan);
  return true;
}

bool validatePlan(const MixPlanData& p, std::string* error) {
  std::string scratch;
  std::string& err = error != nullptr ? *error : scratch;
  err.clear();
  if (!(p.takeoverMs >= 0) || !(p.cueMs >= 0) || !(p.handoffMs >= 0)) {
    err = "plan: takeoverMs, cueMs and handoffMs must be >= 0";
    return false;
  }
  if (!inRange(p.levelDb, -24, 12)) { err = "plan: levelDb outside -24..12"; return false; }
  if (!inRange(p.limiterCeilingDb, -12, 0)) { err = "plan: limiterCeilingDb outside -12..0"; return false; }
  if (p.echoMs != 0 && !inRange(p.echoMs, 60, 2000)) { err = "plan: echoMs outside 60..2000"; return false; }
  if (!inRange(p.echoFeedback, 0, 0.9)) { err = "plan: echoFeedback outside 0..0.9"; return false; }
  if (!p.outEcho.empty() && p.echoMs == 0) { err = "plan: outEcho needs echoMs"; return false; }
  if (!p.outRate.empty() && std::fabs(p.outRate.pts.front().value - 1.0) > 1e-6) {
    err = "plan: outRate must start at 1";
    return false;
  }
  return validateEnvelope(p.outGain, "outGain", 0, 4, &err) &&
         validateEnvelope(p.inGain, "inGain", 0, 4, &err) &&
         validateEnvelope(p.outLowDb, "outLowDb", -36, 12, &err) &&
         validateEnvelope(p.inLowDb, "inLowDb", -36, 12, &err) &&
         validateEnvelope(p.outLpHz, "outLpHz", 20, 20000, &err) &&
         validateEnvelope(p.outHpHz, "outHpHz", 20, 20000, &err) &&
         validateEnvelope(p.inHpHz, "inHpHz", 20, 20000, &err) &&
         validateEnvelope(p.inRate, "inRate", 0.5, 2.0, &err) &&
         validateEnvelope(p.outMidDb, "outMidDb", -24, 12, &err) &&
         validateEnvelope(p.inMidDb, "inMidDb", -24, 12, &err) &&
         validateEnvelope(p.outHighDb, "outHighDb", -36, 12, &err) &&
         validateEnvelope(p.inHighDb, "inHighDb", -36, 12, &err) &&
         validateEnvelope(p.outRate, "outRate", 0.5, 2.0, &err) &&
         validateEnvelope(p.outEcho, "outEcho", 0, 1, &err) &&
         validateEnvelope(p.outWidth, "outWidth", 0, 1, &err);
}

double envelopeValue(const Envelope& env, double tMs, double whenEmpty) {
  const auto& pts = env.pts;
  if (pts.empty()) return whenEmpty;
  if (tMs <= pts.front().tMs) return pts.front().value;
  if (tMs >= pts.back().tMs) return pts.back().value;
  size_t i = 1;
  while (pts[i].tMs < tMs) ++i;
  const EnvPoint& a = pts[i - 1];
  const EnvPoint& b = pts[i];
  const double u = (tMs - a.tMs) / (b.tMs - a.tMs);
  if (b.curve == Curve::kExp && a.value > 0 && b.value > 0) {
    return a.value * std::pow(b.value / a.value, u);
  }
  return a.value + (b.value - a.value) * u;
}

double planMixMs(const MixPlanData& p) {
  double end = 0;
  for (const Envelope* e : {&p.outGain, &p.inGain, &p.outLowDb, &p.inLowDb, &p.outLpHz, &p.outHpHz,
                            &p.inHpHz, &p.inRate, &p.outMidDb, &p.inMidDb, &p.outHighDb, &p.inHighDb,
                            &p.outRate, &p.outEcho, &p.outWidth}) {
    if (!e->pts.empty()) end = std::max(end, e->pts.back().tMs);
  }
  return end;
}

std::string describeEnvelope(const Envelope& env) {
  std::string s = "[";
  char buf[96];
  for (size_t i = 0; i < env.pts.size(); ++i) {
    std::snprintf(buf, sizeof buf, "%s(%.1f, %.4f%s)", i ? " " : "", env.pts[i].tMs, env.pts[i].value,
                  env.pts[i].curve == Curve::kExp ? ", exp" : "");
    s += buf;
  }
  return s + "]";
}

}  // namespace minemix
