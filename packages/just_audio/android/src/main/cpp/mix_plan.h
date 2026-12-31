// MixPlan: the C++ twin of lib/services/transition/mix_plan.dart (docs/PLAN-automix-v2.md
// section 3.4). Dart plans a transition once and sends this as JSON; the renderer
// (mix_renderer.h) turns it into audio. Parsing and validation live here so the phone
// (JNI) and the host CLI read plans through exactly the same code.
//
// TIME AXIS. Mix time t = 0 is the takeover: frame 0 of the outgoing buffer handed to the
// renderer (A at takeoverMs) and frame 0 of the incoming region (B at cueMs). Every
// envelope is in mix milliseconds.
//
// ENVELOPE. Up to 64 points [tMs, value, curve]. Times are strictly increasing. The curve
// of point i describes the segment that ENDS at point i (the curve of point 0 is unused):
// "linear" is a straight line, "exp" is geometric (v0 * (v1/v0)^u) and needs both values
// > 0. Before the first point the value is the first point's, after the last it is held.
// An empty envelope means "not used": gains default to 1.0 (outGain) / 0.0 (inGain),
// shelves to 0 dB, rate to 1.0.
#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace minemix {

enum class MixType : char { kGapless = 'G', kBeat = 'B', kFilter = 'F', kSegue = 'S', kCrossfade = 'X' };
enum class Curve : uint8_t { kLinear = 0, kExp = 1 };

struct EnvPoint {
  double tMs = 0;
  double value = 0;
  Curve curve = Curve::kLinear;
};

struct Envelope {
  std::vector<EnvPoint> pts;
  bool empty() const { return pts.empty(); }
};

constexpr int kMaxEnvelopePoints = 64;
constexpr double kMinRampMs = 5.0;  // gain / EQ changes never ramp faster than this

struct MixPlanData {
  std::string id;
  std::string outId;
  std::string inId;
  std::string inFile;
  MixType type = MixType::kCrossfade;
  double takeoverMs = 0;
  bool hasOutEnd = false;
  double outEndMs = 0;
  double cueMs = 0;
  // Static gain on the incoming path for the whole mix, dB. The planner uses the
  // inGain envelope for the release back to unity; this is the balance offset.
  double levelDb = 0;
  double limiterCeilingDb = -1.0;
  double handoffMs = 0;

  Envelope outGain;  // linear multiplier on the outgoing song
  Envelope inGain;   // linear multiplier on the incoming song
  Envelope outLowDb; // 200 Hz low-shelf gain on the outgoing song, dB
  Envelope inLowDb;  // same, incoming
  Envelope outLpHz;  // 4th-order Butterworth low-pass on the outgoing song, Hz (empty = bypassed)
  Envelope outHpHz;  // high-pass on the outgoing song
  Envelope inHpHz;   // high-pass on the incoming song
  Envelope inRate;   // incoming speed multiplier: B source advances inRate ms per mix ms
  Envelope outMidDb;   // broad peak at 1 kHz on the outgoing song, dB
  Envelope inMidDb;    // same, incoming
  Envelope outHighDb;  // 3.5 kHz high-shelf gain on the outgoing song, dB
  Envelope inHighDb;   // same, incoming
  Envelope outRate;    // outgoing speed multiplier; starts at 1.0
  Envelope outEcho;    // send (0..1) of the outgoing song, post EQ and pre outGain, into the echo
  Envelope outWidth;   // gain (0..1) of the outgoing song's side signal, 1 = as recorded
  double echoMs = 0;   // echo delay time, 0 = none
  double echoFeedback = 0.45;
};

// Parses a plan. On failure returns false and fills `error` (never throws).
bool parsePlanJson(const std::string& json, MixPlanData* out, std::string* error);

// Same checks as MixPlan.validate() in Dart: monotonic times, value ranges, point count.
bool validatePlan(const MixPlanData& plan, std::string* error);

// Reference evaluation of an envelope at `tMs` (double precision, non-realtime). The
// renderer's per-sample cursors must agree with this to well under 0.01 dB.
double envelopeValue(const Envelope& env, double tMs, double whenEmpty);

// Length of the mix: the last envelope point over all envelopes, ms (0 when none).
double planMixMs(const MixPlanData& plan);

// A compact, stable text form of an envelope for test failure messages.
std::string describeEnvelope(const Envelope& env);

}  // namespace minemix
