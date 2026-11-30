-keepattributes *Annotation*
# strip debug-only logging from release builds
-assumenosideeffects class android.util.Log {
    public static int d(...);
    public static int v(...);
}
-dontwarn org.checkerframework.**
-dontwarn javax.annotation.**
