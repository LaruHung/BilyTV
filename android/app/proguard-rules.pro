# BiliTV — R8 rules (merged from upstream; media_kit rules dropped: not used)

# Flutter 相关
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# App MethodChannel host (codec detection)
-keep class com.bili.tv.bili_tv_app.MainActivity { *; }

# ExoPlayer / Media3 (video_player_android) — keep to avoid reflective-loading surprises
-keep class androidx.media3.** { *; }
-dontwarn androidx.media3.**

# Google Play Core (不需要，忽略警告)
-dontwarn com.google.android.play.core.**

# Android 系统
-dontwarn android.**
-dontwarn androidx.**

# 保持 native 方法
-keepclasseswithmembernames class * {
    native <methods>;
}
