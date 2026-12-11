package com.lanke.nagomusic.lyrico

import com.dokar.quickjs.QuickJs
import com.dokar.quickjs.binding.function
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.charset.StandardCharsets

/**
 * 基于 QuickJS-kt 的 Lyrico 插件执行器，兼容 `script`（含 `includeDirs`）与
 * `module`（ESM, Host API 5）两种插件格式，支持同步与 async/Promise 导出函数。
 */
class LyricoPluginRuntime(
    private val appVersionName: String,
    private val appVersionCode: Int,
) {
    suspend fun invokePlugin(
        pluginDirPath: String,
        manifestJson: String,
        functionName: String,
        requestJson: String,
    ): String = withContext(Dispatchers.IO) {
        val pluginDir = File(pluginDirPath)
        val manifest = JSONObject(manifestJson)
        val pluginId = manifest.optString("id", "unknown.plugin")
        val entry = manifest.optString("entry", "source.js")
        val scriptType = manifest.optString("scriptType", "script")
        val includeDirs = manifest.optJSONArray("includeDirs") ?: JSONArray()

        val hostApi = LyricoHostApi(
            pluginId = pluginId,
            pluginDir = pluginDir,
            appVersionName = appVersionName,
            appVersionCode = appVersionCode,
        )

        val quickJs = QuickJs.create(jobDispatcher = Dispatchers.IO)

        try {
            withTimeout(25_000L) {
                quickJs.function("__hostCall") { args ->
                    val action = args.getOrNull(0)?.toString() ?: ""
                    val payload = args.getOrNull(1)?.toString() ?: "{}"
                    hostApi.dispatch(action, payload)
                }
                quickJs.evaluate<Any?>(BOOTSTRAP_JS, filename = "lyrico_bootstrap.js")

                if (scriptType == "module") {
                    registerPluginModules(quickJs, pluginDir)
                    val entryNormalized = normalizeRelativePath(entry)
                    val invokeModule = """
                        import * as __mod from "./$entryNormalized";
                        const __fn = __mod["$functionName"] || (__mod.default && __mod.default["$functionName"]);
                        if (typeof __fn !== "function") {
                          globalThis.__lyricoResult = "null";
                        } else {
                          const __req = JSON.parse(${JSONObject.quote(requestJson)});
                          const __res = await __fn(__req);
                          globalThis.__lyricoResult = JSON.stringify(__res === undefined ? null : __res);
                        }
                    """.trimIndent()
                    quickJs.evaluate<Any?>(
                        invokeModule,
                        filename = "__lyrico_entry.mjs",
                        asModule = true,
                    )
                    quickJs.evaluate<String>("globalThis.__lyricoResult || 'null'")
                } else {
                    val sb = StringBuilder()
                    for (i in 0 until includeDirs.length()) {
                        val dirRel = includeDirs.optString(i).trim()
                        if (dirRel.isEmpty()) continue
                        val dir = resolveSafe(pluginDir, dirRel) ?: continue
                        if (!dir.isDirectory) continue
                        val files = dir.walkTopDown()
                            .filter { it.isFile && it.name.endsWith(".js") }
                            .sortedBy { it.relativeTo(pluginDir).path.replace('\\', '/') }
                            .toList()
                        for (f in files) {
                            sb.append("\n// --- include: ${f.name} ---\n")
                            sb.append(f.readText(StandardCharsets.UTF_8))
                            sb.append("\n")
                        }
                    }
                    val entryFile = resolveSafe(pluginDir, entry)
                        ?: throw IllegalStateException("Plugin entry not found: $entry")
                    sb.append("\n// --- entry: $entry ---\n")
                    sb.append(entryFile.readText(StandardCharsets.UTF_8))
                    sb.append("\n")

                    quickJs.evaluate<Any?>(sb.toString(), filename = entry)
                    val invokeScript = """
                        (async () => {
                          try {
                            const __fn = globalThis["$functionName"];
                            const __req = JSON.parse(${JSONObject.quote(requestJson)});
                            const __res = typeof __fn === "function" ? await __fn(__req) : null;
                            globalThis.__lyricoResult = JSON.stringify(__res === undefined ? null : __res);
                          } catch (error) {
                            globalThis.__lyricoError = String(error);
                          }
                        })();
                        void 0;
                    """.trimIndent()
                    // QuickJS drains pending jobs but returns the Promise itself for a script.
                    quickJs.evaluate<Any?>(invokeScript, filename = "__lyrico_invoke.js")
                    val failure = quickJs.evaluate<String?>("globalThis.__lyricoError ?? null")
                    if (failure != null) throw IllegalStateException(failure)
                    quickJs.evaluate<String>("globalThis.__lyricoResult || 'null'")
                }
            }
        } finally {
            quickJs.close()
        }
    }

    private fun registerPluginModules(quickJs: QuickJs, pluginDir: File) {
        if (!pluginDir.isDirectory) return
        val files = pluginDir.walkTopDown()
            .filter {
                it.isFile && (it.name.endsWith(".js") || it.name.endsWith(".mjs"))
            }
            .sortedBy { it.relativeTo(pluginDir).path.replace('\\', '/') }
            .toList()
        for (file in files) {
            val rel = normalizeRelativePath(file.relativeTo(pluginDir).path)
            if (rel.isEmpty()) continue
            val code = file.readText(StandardCharsets.UTF_8)
            quickJs.addModule(name = rel, code = code)
        }
    }

    private fun normalizeRelativePath(path: String): String {
        val parts = path.replace('\\', '/').split('/')
        val stack = ArrayDeque<String>()
        for (p in parts) {
            when (p) {
                "", "." -> {}
                ".." -> if (stack.isNotEmpty()) stack.removeLast()
                else -> stack.addLast(p)
            }
        }
        return stack.joinToString("/")
    }

    private fun resolveSafe(root: File, relative: String): File? {
        if (relative.contains('\u0000')) return null
        val rootCanonical = root.canonicalFile
        val target = File(rootCanonical, relative).canonicalFile
        if (!target.path.startsWith(rootCanonical.path)) return null
        return target
    }

    companion object {
        private val BOOTSTRAP_JS = """
            (function() {
              function call(action, payload) {
                return __hostCall(action, JSON.stringify(payload || {}));
              }
              function callJson(action, payload) {
                var raw = call(action, payload);
                return raw ? JSON.parse(raw) : null;
              }
              var Platform = {
                app: {
                  getInfo: function() { return callJson("app.getInfo"); },
                  getUserAgent: function() { return call("app.getUserAgent"); }
                },
                runtime: {
                  getInfo: function() { return callJson("runtime.getInfo"); }
                },
                cache: {
                  get: function(key) { return call("cache.get", { key: String(key || "") }); },
                  set: function(key, value, ttlMs) {
                    call("cache.set", { key: String(key || ""), value: String(value || ""), ttlMs: Number(ttlMs || 0) });
                  },
                  remove: function(key) { call("cache.remove", { key: String(key || "") }); },
                  clear: function() { call("cache.clear"); }
                },
                i18n: {
                  getLocale: function() { return call("i18n.getLocale"); },
                  t: function(key) {
                    var extra = [];
                    for (var i = 1; i < arguments.length; i++) extra.push(String(arguments[i]));
                    return call("i18n.t", { key: String(key || ""), args: extra });
                  }
                },
                crypto: {
                  md5: function(text) { return call("crypto.md5", { text: String(text || "") }); },
                  aesEcbPkcs5EncryptBase64: function(text, key) {
                    return call("crypto.aesEcbPkcs5EncryptBase64", { text: String(text || ""), key: String(key || "") });
                  },
                  aesEcbPkcs5EncryptHex: function(text, key) {
                    return call("crypto.aesEcbPkcs5EncryptHex", { text: String(text || ""), key: String(key || "") });
                  },
                  aesEcbPkcs5DecryptBase64ToText: function(base64, key) {
                    return call("crypto.aesEcbPkcs5DecryptBase64ToText", { base64: String(base64 || ""), key: String(key || "") });
                  }
                },
                base64: {
                  encodeText: function(text) { return call("base64.encodeText", { text: String(text || "") }); },
                  decodeText: function(base64) { return call("base64.decodeText", { base64: String(base64 || "") }); },
                  dropBytes: function(base64, count) { return call("base64.dropBytes", { base64: String(base64 || ""), count: Number(count || 0) }); },
                  decodeBytes: function(base64) { return callJson("base64.decodeBytes", { base64: String(base64 || "") }) || []; },
                  encodeBytes: function(bytes) { return call("base64.encodeBytes", { bytes: Array.from(bytes || []) }); },
                  encodeUrlText: function(text) { return call("base64.encodeUrlText", { text: String(text || "") }); },
                  decodeUrlText: function(base64Url) { return call("base64.decodeUrlText", { base64Url: String(base64Url || "") }); },
                  encodeUrlBytes: function(bytes) { return call("base64.encodeUrlBytes", { bytes: Array.from(bytes || []) }); },
                  decodeUrlBytes: function(base64Url) { return callJson("base64.decodeUrlBytes", { base64Url: String(base64Url || "") }) || []; },
                  toUrl: function(base64) { return call("base64.toUrl", { base64: String(base64 || "") }); },
                  fromUrl: function(base64Url) { return call("base64.fromUrl", { base64Url: String(base64Url || "") }); }
                },
                bytes: {
                  xor: function(bytes, key) { return callJson("bytes.xor", { bytes: Array.from(bytes || []), key: Array.from(key || []) }) || []; },
                  xorBase64: function(base64, key) { return call("bytes.xorBase64", { base64: String(base64 || ""), key: Array.from(key || []) }); }
                },
                compression: {
                  inflateBytesToText: function(bytes) { return call("compression.inflateBytesToText", { bytes: Array.from(bytes || []) }); },
                  inflateBase64ToText: function(base64) { return call("compression.inflateBase64ToText", { base64: String(base64 || "") }); }
                },
                http: {
                  getText: function(url, options) { return call("http.getText", { url: String(url || ""), options: options || {} }); },
                  postText: function(url, body, options) { return call("http.postText", { url: String(url || ""), body: String(body || ""), options: options || {} }); },
                  postBytes: function(url, body, options) { return call("http.postBytes", { url: String(url || ""), body: String(body || ""), options: options || {} }); },
                  get: function(url, options) { return callJson("http.get", { url: String(url || ""), options: options || {} }); },
                  post: function(url, body, options) { return callJson("http.post", { url: String(url || ""), body: String(body || ""), options: options || {} }); },
                  getBytes: function(url, options) { return callJson("http.getBytes", { url: String(url || ""), options: options || {} }); },
                  postBytesResponse: function(url, body, options) { return callJson("http.postBytesResponse", { url: String(url || ""), body: String(body || ""), options: options || {} }); }
                },
                xml: {
                  getRootAttributes: function(xml) { return callJson("xml.getRootAttributes", { xml: String(xml || "") }) || {}; },
                  findElements: function(xml, query) { return callJson("xml.findElements", { xml: String(xml || ""), query: query || {} }) || []; },
                  replaceChildrenByAttr: function(xml, options) { return call("xml.replaceChildrenByAttr", { xml: String(xml || ""), options: options || {} }); },
                  removeElements: function(xml, query) { return call("xml.removeElements", { xml: String(xml || ""), query: query || {} }); }
                },
                log: {
                  debug: function(a, b) { call("log.debug", b === undefined ? { tag: "PlatformPlugin", message: String(a || "") } : { tag: String(a || ""), message: String(b || "") }); return ""; },
                  warn: function(a, b) { call("log.warn", b === undefined ? { tag: "PlatformPlugin", message: String(a || "") } : { tag: String(a || ""), message: String(b || "") }); return ""; },
                  error: function(a, b) { call("log.error", b === undefined ? { tag: "PlatformPlugin", message: String(a || "") } : { tag: String(a || ""), message: String(b || "") }); return ""; }
                }
              };
              globalThis.Platform = Platform;
              globalThis.app = Platform.app;
              globalThis.runtime = Platform.runtime;
              globalThis.console = {
                log: function() { Platform.log.debug("PluginConsole", Array.prototype.join.call(arguments, " ")); },
                warn: function() { Platform.log.warn("PluginConsole", Array.prototype.join.call(arguments, " ")); },
                error: function() { Platform.log.error("PluginConsole", Array.prototype.join.call(arguments, " ")); }
              };
            })();
        """.trimIndent()
    }
}
