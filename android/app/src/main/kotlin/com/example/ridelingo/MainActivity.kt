package com.example.ridelingo

import android.content.Intent
import android.speech.tts.TextToSpeech
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ridelingo/tts")
            .setMethodCallHandler { call, result ->
                if (call.method == "openInstallSettings") {
                    try {
                        startActivity(Intent(TextToSpeech.Engine.ACTION_INSTALL_TTS_DATA))
                        result.success(null)
                    } catch (error: Exception) {
                        result.error("tts_settings_unavailable", error.message, null)
                    }
                } else {
                    result.notImplemented()
                }
            }
    }
}
