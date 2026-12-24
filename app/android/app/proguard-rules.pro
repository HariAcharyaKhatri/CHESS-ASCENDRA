# Keep JNA classes used by Vosk native bindings.
-keep class com.sun.jna.** { *; }
-keepclassmembers class * extends com.sun.jna.* {
    public *;
}
-dontwarn com.sun.jna.**

# Keep Vosk JNI/JNA API surface including grammar and alternatives.
-keep class org.vosk.** { *; }
-keepclassmembers class org.vosk.** {
    native <methods>;
    public void setGrammar(...);
    public void setMaxAlternatives(...);
}
-keepclasseswithmembernames class * {
    native <methods>;
}
