// JNI surface of libminemix: com.ryanheise.just_audio.mix.MixNative.
// Names are the mangled form (the underscore in "just_audio" becomes _1); keep
// them in step with MixNative.java and consumer-rules.pro.
#include <jni.h>

#include "minemix.h"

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

}  // extern "C"
