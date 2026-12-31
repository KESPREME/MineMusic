# AutoMix: JNI binds MixNative's native methods by name; R8 must not rename them.
-keep class com.ryanheise.just_audio.mix.MixNative {
    native <methods>;
}
