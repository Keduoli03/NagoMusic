package com.lanke.nagomusic

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import io.github.proify.lyricon.lyric.model.LyricWord
import io.github.proify.lyricon.lyric.model.RichLyricLine
import io.github.proify.lyricon.lyric.model.Song
import io.github.proify.lyricon.provider.LyriconFactory
import io.github.proify.lyricon.provider.LyriconProvider

// The audio engine can outlive the activity during background playback.
class LyriconPlugin : FlutterPlugin {
    private lateinit var channel: MethodChannel
    private var provider: LyriconProvider? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "com.lanke.nagomusic/lyricon")
        channel.setMethodCallHandler { call, result ->
            val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
            val position = toLong(args["position"]).coerceAtLeast(0)
            val player = provider?.player
            when (call.method) {
                "setServiceEnabled" -> {
                    if (args["enabled"] != true) {
                        releaseProvider()
                    } else if (provider == null) {
                        val instance = LyriconFactory.createProvider(binding.applicationContext)
                        instance.autoSync = true
                        instance.register()
                        provider = instance
                    }
                }
                "setSong" -> if (player != null) {
                    player.setPlaybackState(args["isPlaying"] == true)
                    player.setSong(if (args["id"] == null) null else parseSong(args))
                    player.setPosition(position)
                    player.setDisplayTranslation(args["displayTranslation"] == true)
                }
                "setPlaybackState" -> {
                    player?.setPlaybackState(args["isPlaying"] == true)
                    player?.setPosition(position)
                }
                "updatePosition" -> player?.setPosition(position)
                "seekTo" -> player?.seekTo(position)
                else -> return@setMethodCallHandler result.notImplemented()
            }
            result.success(null)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        releaseProvider()
    }

    private fun releaseProvider() {
        val instance = provider ?: return
        provider = null
        try {
            instance.unregister()
        } finally {
            instance.destroy()
        }
    }

    private fun toLong(value: Any?) = (value as? Number)?.toLong() ?: 0L

    private fun parseSong(args: Map<*, *>): Song {
        val lyrics = (args["lyrics"] as? List<*>)?.mapNotNull { item ->
            val lineMap = item as? Map<*, *> ?: return@mapNotNull null
            val begin = toLong(lineMap["begin"])
            val end = toLong(lineMap["end"])
            val words = (lineMap["words"] as? List<*>)?.mapNotNull word@{ wordItem ->
                val wordMap = wordItem as? Map<*, *> ?: return@word null
                LyricWord(
                    begin = toLong(wordMap["begin"]),
                    end = toLong(wordMap["end"]),
                    text = wordMap["text"] as? String
                )
            }
            RichLyricLine(
                begin = begin,
                end = end,
                text = lineMap["text"] as? String,
                translation = lineMap["translation"] as? String,
                words = words
            )
        } ?: emptyList()
        return Song(
            id = args["id"]?.toString(),
            name = args["name"] as? String,
            artist = args["artist"] as? String,
            duration = toLong(args["duration"]),
            lyrics = lyrics
        )
    }
}
