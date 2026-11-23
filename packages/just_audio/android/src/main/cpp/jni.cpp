// JNI surface of libminemix: com.ryanheise.just_audio.mix.MixNative.
// Names are the mangled form (the underscore in "just_audio" becomes _1); keep
// them in step with MixNative.java and consumer-rules.pro.
//
// Audio crosses as DIRECT ByteBuffers holding interleaved stereo float32 in native byte
// order, 4-byte aligned: no copy, no JNI array pinning on the audio thread. Errors never
// throw into the JVM: a call returns a negative code (or 0 for open()) and the message is
// kept per thread for nativeLastError().
#include <jni.h>

#include <cmath>
#include <cstdint>
#include <exception>
#include <new>
#include <string>

#include "minemix.h"
#include "mix_plan.h"
#include "mix_renderer.h"

namespace {

constexpr jint kErrInvalid = -1;    // bad plan, rate or arguments (see the message)
constexpr jint kErrBuffer = -2;     // a buffer is not direct, too small or misaligned
constexpr jint kErrInternal = -3;   // out of memory or another exception

thread_local std::string g_lastError;

// The address of a direct buffer that holds at least `frames` stereo float frames.
// `required` = false lets a null buffer through when frames == 0.
bool floatBuffer(JNIEnv* env, jobject buf, jint frames, bool required, const char* what, float** out) {
  *out = nullptr;
  if (buf == nullptr) {
    if (!required && frames == 0) return true;
    g_lastError = std::string(what) + " is null";
    return false;
  }
  if (frames < 0) {
    g_lastError = std::string(what) + ": negative frame count";
    return false;
  }
  void* p = env->GetDirectBufferAddress(buf);
  const jlong cap = env->GetDirectBufferCapacity(buf);
  if (p == nullptr || cap < static_cast<jlong>(frames) * 8) {
    g_lastError = std::string(what) + " is not a direct buffer with room for the frames";
    return false;
  }
  if ((reinterpret_cast<uintptr_t>(p) & 3u) != 0) {
    g_lastError = std::string(what) + " is not 4-byte aligned";
    return false;
  }
  *out = static_cast<float*>(p);
  return true;
}

bool readPlan(JNIEnv* env, jstring planJson, minemix::MixPlanData* plan) {
  if (planJson == nullptr) {
    g_lastError = "plan is null";
    return false;
  }
  const char* utf = env->GetStringUTFChars(planJson, nullptr);
  if (utf == nullptr) {
    g_lastError = "plan: out of memory";
    return false;
  }
  const std::string text(utf);
  env->ReleaseStringUTFChars(planJson, utf);
  std::string err;
  if (!minemix::parsePlanJson(text, plan, &err)) {
    g_lastError = err;
    return false;
  }
  return true;
}

// info: [mixFrames, resumeMs, latencyFrames, deepestLimiterGainDb] (as many as it has room for).
void writeInfo(JNIEnv* env, jdoubleArray info, int64_t mixFrames, double resumeMs, int latency, double lowestGain) {
  if (info == nullptr) return;
  const jsize n = env->GetArrayLength(info);
  const double v[4] = {static_cast<double>(mixFrames), resumeMs, static_cast<double>(latency),
                       lowestGain > 0 ? 20.0 * std::log10(lowestGain) : -120.0};
  env->SetDoubleArrayRegion(info, 0, n < 4 ? n : 4, v);
}

minemix::RenderOptions optionsFor(jint sampleRate, jboolean dither) {
  minemix::RenderOptions o;
  o.sampleRate = sampleRate;
  o.pcm16Dither = dither == JNI_TRUE;
  return o;
}

}  // namespace

extern "C" {

JNIEXPORT jstring JNICALL
Java_com_ryanheise_just_1audio_mix_MixNative_nativeVersion(JNIEnv* env, jclass) {
  return env->NewStringUTF(minemix::version());
}

JNIEXPORT jstring JNICALL
Java_com_ryanheise_just_1audio_mix_MixNative_nativeSelfTest(JNIEnv* env, jclass) {
  // selfTest() never throws, so no C++ exception can cross into the JVM.
  const minemix::SelfTestResult result = minemix::selfTest();
  return env->NewStringUTF(result.detail.c_str());
}

JNIEXPORT jstring JNICALL
Java_com_ryanheise_just_1audio_mix_MixNative_nativeLastError(JNIEnv* env, jclass) {
  return env->NewStringUTF(g_lastError.c_str());
}

// One-shot render of a whole mix (offline use, tests, the dump tools). Returns the frames
// written to `out` (exactly the mix length) or a negative code.
JNIEXPORT jint JNICALL
Java_com_ryanheise_just_1audio_mix_MixNative_nativeRender(JNIEnv* env, jclass, jstring planJson, jobject a,
                                                          jint aFrames, jobject b, jint bFrames, jint sampleRate,
                                                          jboolean dither, jobject out, jint outCapacityFrames,
                                                          jdoubleArray info) {
  try {
    g_lastError.clear();
    minemix::MixPlanData plan;
    if (!readPlan(env, planJson, &plan)) return kErrInvalid;
    float *pa = nullptr, *pb = nullptr, *po = nullptr;
    if (!floatBuffer(env, a, aFrames, false, "a", &pa) || !floatBuffer(env, b, bFrames, false, "b", &pb) ||
        !floatBuffer(env, out, outCapacityFrames, true, "out", &po)) {
      return kErrBuffer;
    }
    minemix::RenderStats stats;
    std::string err;
    const int64_t n = minemix::renderMix(plan, pa, aFrames, pb, bFrames, optionsFor(sampleRate, dither), po,
                                         outCapacityFrames, &stats, &err);
    if (n < 0) {
      g_lastError = err;
      return kErrInvalid;
    }
    writeInfo(env, info, stats.mixFrames, stats.resumeMs, stats.latencyFrames, stats.lowestLimiterGain);
    return static_cast<jint>(n);
  } catch (const std::bad_alloc&) {
    g_lastError = "out of memory";
    return kErrInternal;
  } catch (const std::exception& e) {
    g_lastError = e.what();
    return kErrInternal;
  } catch (...) {
    g_lastError = "unknown exception";
    return kErrInternal;
  }
}

// Streaming: open a renderer for one plan and its incoming region (copied), then feed it
// the outgoing song's frames as they arrive. Returns a handle, or 0 (see lastError).
JNIEXPORT jlong JNICALL
Java_com_ryanheise_just_1audio_mix_MixNative_nativeOpen(JNIEnv* env, jclass, jstring planJson, jobject b,
                                                        jint bFrames, jint sampleRate, jboolean dither,
                                                        jdoubleArray info) {
  try {
    g_lastError.clear();
    minemix::MixPlanData plan;
    if (!readPlan(env, planJson, &plan)) return 0;
    float* pb = nullptr;
    if (!floatBuffer(env, b, bFrames, false, "b", &pb)) return 0;
    minemix::MixRenderer* r = new minemix::MixRenderer();
    std::string err;
    if (!r->prepare(plan, pb, bFrames, optionsFor(sampleRate, dither), &err)) {
      g_lastError = err;
      delete r;
      return 0;
    }
    writeInfo(env, info, r->mixFrames(), r->resumeMs(), r->latencyFrames(), 1.0);
    return reinterpret_cast<jlong>(r);
  } catch (const std::exception& e) {
    g_lastError = e.what();
    return 0;
  } catch (...) {
    g_lastError = "unknown exception";
    return 0;
  }
}

// Renders `frames` frames: `a` = the outgoing song's next frames (null = silence), `out`
// receives the mix, delayed by the limiter latency (see mix_renderer.h). Real-time safe.
JNIEXPORT jint JNICALL
Java_com_ryanheise_just_1audio_mix_MixNative_nativeProcess(JNIEnv* env, jclass, jlong handle, jobject a, jobject out,
                                                           jint frames) {
  if (handle == 0) return kErrInvalid;
  float *pa = nullptr, *po = nullptr;
  if (!floatBuffer(env, a, frames, false, "a", &pa) || !floatBuffer(env, out, frames, true, "out", &po)) {
    return kErrBuffer;
  }
  reinterpret_cast<minemix::MixRenderer*>(handle)->process(pa, po, frames);
  return frames;
}

JNIEXPORT void JNICALL
Java_com_ryanheise_just_1audio_mix_MixNative_nativeClose(JNIEnv*, jclass, jlong handle) {
  delete reinterpret_cast<minemix::MixRenderer*>(handle);
}

}  // extern "C"
