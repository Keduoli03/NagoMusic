package com.lanke.nagomusic.lyrico

import android.util.Base64
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import org.w3c.dom.Document
import org.w3c.dom.Element
import org.w3c.dom.Node
import org.xml.sax.InputSource
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.io.StringReader
import java.io.StringWriter
import java.net.HttpURLConnection
import java.net.URL
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.zip.GZIPInputStream
import java.util.zip.Inflater
import java.util.zip.InflaterInputStream
import javax.crypto.Cipher
import javax.crypto.spec.SecretKeySpec
import javax.xml.parsers.DocumentBuilderFactory
import javax.xml.transform.OutputKeys
import javax.xml.transform.TransformerFactory
import javax.xml.transform.dom.DOMSource
import javax.xml.transform.stream.StreamResult

/**
 * Lyrico 插件宿主 API（Host API 1–5）的 Android 原生实现。
 *
 * 所有方法均由 QuickJS 后台线程通过 `__hostCall(action, jsonPayload)` 同步调用，
 * 不阻塞主线程；网络、加密、解压、XML 均直接复用 Android JDK 原生实现。
 */
class LyricoHostApi(
    private val pluginId: String,
    private val pluginDir: File,
    private val appVersionName: String,
    private val appVersionCode: Int,
) {
    companion object {
        private const val TAG = "LyricoPlugin"
        private const val MAX_HTTP_BYTES = 8 * 1024 * 1024
        private val sharedCache = ConcurrentHashMap<String, ConcurrentHashMap<String, CacheEntry>>()

        private data class CacheEntry(val value: String, val expiresAtMs: Long)

        fun clearPluginCache(pluginId: String) {
            sharedCache.remove(pluginId)
        }
    }

    private val pluginCache: ConcurrentHashMap<String, CacheEntry>
        get() = sharedCache.computeIfAbsent(pluginId) { ConcurrentHashMap() }

    private val i18nResources: Map<String, String> by lazy { loadLocaleStrings() }

    fun dispatch(action: String, payloadJson: String): String {
        val args = try {
            JSONObject(payloadJson)
        } catch (_: Throwable) {
            JSONObject()
        }
        return when (action) {
            "app.getInfo" -> JSONObject().apply {
                put("name", "NagoMusic")
                put("packageName", "com.lanke.nagomusic")
                put("versionName", appVersionName)
                put("versionCode", appVersionCode)
                put("buildType", "release")
                put("debug", false)
            }.toString()

            "app.getUserAgent" -> "Lyrico/$appVersionName"

            "runtime.getInfo" -> JSONObject().apply {
                put("pluginApiVersion", 5)
                put("hostApiVersion", 5)
                put("supportedScriptTypes", JSONArray(listOf("script", "module")))
                put("engine", "quickjs")
                put("engineVersion", JSONObject.NULL)
                put(
                    "supportedHostApis",
                    JSONArray(
                        listOf(
                            "app.info", "app.userAgent", "runtime.info",
                            "cache.get", "cache.set", "cache.remove", "cache.clear",
                            "i18n.getLocale", "i18n.t",
                            "crypto.md5", "crypto.aesEcbPkcs5EncryptBase64",
                            "crypto.aesEcbPkcs5EncryptHex", "crypto.aesEcbPkcs5DecryptBase64ToText",
                            "base64.encodeText", "base64.decodeText", "base64.dropBytes",
                            "base64.decodeBytes", "base64.encodeBytes",
                            "base64.encodeUrlText", "base64.decodeUrlText",
                            "base64.encodeUrlBytes", "base64.decodeUrlBytes",
                            "base64.toUrl", "base64.fromUrl",
                            "bytes.xor", "bytes.xorBase64",
                            "compression.inflateBytesToText", "compression.inflateBase64ToText",
                            "http.getText", "http.postText", "http.postBytes",
                            "http.get", "http.post", "http.getBytes", "http.postBytesResponse",
                            "xml.getRootAttributes", "xml.findElements",
                            "xml.replaceChildrenByAttr", "xml.removeElements",
                            "log.debug", "log.warn", "log.error",
                        )
                    )
                )
            }.toString()

            "cache.get" -> cacheGet(args.optString("key"))
            "cache.set" -> {
                cacheSet(args.optString("key"), args.optString("value"), args.optLong("ttlMs", 0L))
                ""
            }
            "cache.remove" -> {
                pluginCache.remove(args.optString("key"))
                ""
            }
            "cache.clear" -> {
                pluginCache.clear()
                ""
            }

            "i18n.getLocale" -> Locale.getDefault().toLanguageTag()
            "i18n.t" -> formatI18n(args.optString("key"), args.optJSONArray("args"))

            "crypto.md5" -> md5Hex(args.optString("text"))
            "crypto.aesEcbPkcs5EncryptBase64" -> aesEcbEncrypt(
                args.optString("text"),
                args.optString("key"),
                hex = false,
            )
            "crypto.aesEcbPkcs5EncryptHex" -> aesEcbEncrypt(
                args.optString("text"),
                args.optString("key"),
                hex = true,
            )
            "crypto.aesEcbPkcs5DecryptBase64ToText" -> aesEcbDecryptBase64(
                args.optString("base64"),
                args.optString("key"),
            )

            "base64.encodeText" -> Base64.encodeToString(
                args.optString("text").toByteArray(StandardCharsets.UTF_8),
                Base64.NO_WRAP,
            )
            "base64.decodeText" -> String(
                decodeBase64Safe(args.optString("base64")),
                StandardCharsets.UTF_8,
            )
            "base64.dropBytes" -> {
                val raw = decodeBase64Safe(args.optString("base64"))
                val drop = args.optInt("count", 0).coerceIn(0, raw.size)
                Base64.encodeToString(raw.copyOfRange(drop, raw.size), Base64.NO_WRAP)
            }
            "base64.decodeBytes" -> bytesToJsonArray(decodeBase64Safe(args.optString("base64")))
            "base64.encodeBytes" -> Base64.encodeToString(
                jsonArrayToBytes(args.optJSONArray("bytes")),
                Base64.NO_WRAP,
            )
            "base64.encodeUrlText" -> Base64.encodeToString(
                args.optString("text").toByteArray(StandardCharsets.UTF_8),
                Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING,
            )
            "base64.decodeUrlText" -> String(
                decodeBase64UrlSafe(args.optString("base64Url")),
                StandardCharsets.UTF_8,
            )
            "base64.encodeUrlBytes" -> Base64.encodeToString(
                jsonArrayToBytes(args.optJSONArray("bytes")),
                Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING,
            )
            "base64.decodeUrlBytes" -> bytesToJsonArray(decodeBase64UrlSafe(args.optString("base64Url")))
            "base64.toUrl" -> Base64.encodeToString(
                decodeBase64Safe(args.optString("base64")),
                Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING,
            )
            "base64.fromUrl" -> Base64.encodeToString(
                decodeBase64UrlSafe(args.optString("base64Url")),
                Base64.NO_WRAP,
            )

            "bytes.xor" -> {
                val data = jsonArrayToBytes(args.optJSONArray("bytes"))
                val key = jsonArrayToBytes(args.optJSONArray("key"))
                bytesToJsonArray(xorBytes(data, key))
            }
            "bytes.xorBase64" -> {
                val data = decodeBase64Safe(args.optString("base64"))
                val key = jsonArrayToBytes(args.optJSONArray("key"))
                Base64.encodeToString(xorBytes(data, key), Base64.NO_WRAP)
            }

            "compression.inflateBytesToText" -> inflateToText(
                jsonArrayToBytes(args.optJSONArray("bytes"))
            )
            "compression.inflateBase64ToText" -> inflateToText(
                decodeBase64Safe(args.optString("base64"))
            )

            "http.getText" -> httpRequest(
                method = "GET",
                url = args.optString("url"),
                body = null,
                options = args.optJSONObject("options"),
                asBytes = false,
                fullResponse = false,
            )
            "http.postText" -> httpRequest(
                method = "POST",
                url = args.optString("url"),
                body = args.optString("body"),
                options = args.optJSONObject("options"),
                asBytes = false,
                fullResponse = false,
            )
            "http.postBytes" -> httpRequest(
                method = "POST",
                url = args.optString("url"),
                body = args.optString("body"),
                options = args.optJSONObject("options"),
                asBytes = true,
                fullResponse = false,
            )
            "http.get" -> httpRequest(
                method = "GET",
                url = args.optString("url"),
                body = null,
                options = args.optJSONObject("options"),
                asBytes = false,
                fullResponse = true,
            )
            "http.post" -> httpRequest(
                method = "POST",
                url = args.optString("url"),
                body = args.optString("body"),
                options = args.optJSONObject("options"),
                asBytes = false,
                fullResponse = true,
            )
            "http.getBytes" -> httpRequest(
                method = "GET",
                url = args.optString("url"),
                body = null,
                options = args.optJSONObject("options"),
                asBytes = true,
                fullResponse = true,
            )
            "http.postBytesResponse" -> httpRequest(
                method = "POST",
                url = args.optString("url"),
                body = args.optString("body"),
                options = args.optJSONObject("options"),
                asBytes = true,
                fullResponse = true,
            )

            "xml.getRootAttributes" -> xmlGetRootAttributes(args.optString("xml"))
            "xml.findElements" -> xmlFindElements(args.optString("xml"), args.optJSONObject("query"))
            "xml.replaceChildrenByAttr" -> xmlReplaceChildrenByAttr(
                args.optString("xml"),
                args.optJSONObject("options"),
            )
            "xml.removeElements" -> xmlRemoveElements(
                args.optString("xml"),
                args.optJSONObject("query"),
            )

            "log.debug" -> {
                Log.d(args.optString("tag", TAG).take(48), args.optString("message"))
                ""
            }
            "log.warn" -> {
                Log.w(args.optString("tag", TAG).take(48), args.optString("message"))
                ""
            }
            "log.error" -> {
                Log.e(args.optString("tag", TAG).take(48), args.optString("message"))
                ""
            }

            else -> ""
        }
    }

    private fun cacheGet(key: String): String {
        if (key.isEmpty()) return ""
        val entry = pluginCache[key] ?: return ""
        if (entry.expiresAtMs > 0L && System.currentTimeMillis() > entry.expiresAtMs) {
            pluginCache.remove(key)
            return ""
        }
        return entry.value
    }

    private fun cacheSet(key: String, value: String, ttlMs: Long) {
        if (key.isEmpty()) return
        val expires = if (ttlMs > 0L) System.currentTimeMillis() + ttlMs else 0L
        pluginCache[key] = CacheEntry(value, expires)
    }

    private fun loadLocaleStrings(): Map<String, String> {
        val localesDir = File(pluginDir, "locales")
        if (!localesDir.isDirectory) return emptyMap()
        val candidates = listOf("zh-Hans.json", "zh-CN.json", "zh.json", "en.json")
        for (name in candidates) {
            val file = File(localesDir, name)
            if (file.isFile) {
                return try {
                    val obj = JSONObject(file.readText(StandardCharsets.UTF_8))
                    val map = mutableMapOf<String, String>()
                    val keys = obj.keys()
                    while (keys.hasNext()) {
                        val k = keys.next()
                        map[k] = obj.optString(k)
                    }
                    map
                } catch (_: Throwable) {
                    emptyMap()
                }
            }
        }
        return emptyMap()
    }

    private fun formatI18n(key: String, args: JSONArray?): String {
        var text = i18nResources[key] ?: key
        if (args != null && args.length() > 0) {
            for (i in 0 until args.length()) {
                val value = args.optString(i)
                text = text.replace("%${i + 1}\$s", value)
                    .replace("%${i + 1}\$d", value)
                    .replace("{$i}", value)
            }
        }
        return text
    }

    private fun md5Hex(text: String): String {
        val digest = MessageDigest.getInstance("MD5")
            .digest(text.toByteArray(StandardCharsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }

    private fun aesEcbEncrypt(text: String, key: String, hex: Boolean): String {
        val cipher = Cipher.getInstance("AES/ECB/PKCS5Padding")
        val keySpec = SecretKeySpec(key.toByteArray(StandardCharsets.UTF_8), "AES")
        cipher.init(Cipher.ENCRYPT_MODE, keySpec)
        val encrypted = cipher.doFinal(text.toByteArray(StandardCharsets.UTF_8))
        return if (hex) {
            encrypted.joinToString("") { "%02X".format(it) }
        } else {
            Base64.encodeToString(encrypted, Base64.NO_WRAP)
        }
    }

    private fun aesEcbDecryptBase64(base64Text: String, key: String): String {
        val cipher = Cipher.getInstance("AES/ECB/PKCS5Padding")
        val keySpec = SecretKeySpec(key.toByteArray(StandardCharsets.UTF_8), "AES")
        cipher.init(Cipher.DECRYPT_MODE, keySpec)
        val decrypted = cipher.doFinal(decodeBase64Safe(base64Text))
        return String(decrypted, StandardCharsets.UTF_8)
    }

    private fun decodeBase64Safe(input: String): ByteArray {
        if (input.isEmpty()) return ByteArray(0)
        return try {
            Base64.decode(input, Base64.DEFAULT)
        } catch (_: Throwable) {
            Base64.decode(input, Base64.URL_SAFE or Base64.NO_PADDING)
        }
    }

    private fun decodeBase64UrlSafe(input: String): ByteArray {
        if (input.isEmpty()) return ByteArray(0)
        return Base64.decode(input, Base64.URL_SAFE or Base64.NO_PADDING)
    }

    private fun jsonArrayToBytes(arr: JSONArray?): ByteArray {
        if (arr == null) return ByteArray(0)
        val out = ByteArray(arr.length())
        for (i in 0 until arr.length()) {
            out[i] = (arr.optInt(i) and 0xFF).toByte()
        }
        return out
    }

    private fun bytesToJsonArray(bytes: ByteArray): String {
        val arr = JSONArray()
        for (b in bytes) {
            arr.put(b.toInt() and 0xFF)
        }
        return arr.toString()
    }

    private fun xorBytes(data: ByteArray, key: ByteArray): ByteArray {
        if (key.isEmpty()) return data
        val out = ByteArray(data.size)
        for (i in data.indices) {
            out[i] = (data[i].toInt() xor key[i % key.size].toInt()).toByte()
        }
        return out
    }

    private fun inflateToText(data: ByteArray): String {
        if (data.isEmpty()) return ""
        fun tryInflate(nowrap: Boolean): ByteArray {
            val inflater = Inflater(nowrap)
            try {
                InflaterInputStream(data.inputStream(), inflater).use { input ->
                    val out = ByteArrayOutputStream()
                    val buf = ByteArray(4096)
                    while (true) {
                        val n = input.read(buf)
                        if (n <= 0) break
                        out.write(buf, 0, n)
                    }
                    return out.toByteArray()
                }
            } finally {
                inflater.end()
            }
        }
        val inflated = try {
            tryInflate(nowrap = false)
        } catch (_: Throwable) {
            tryInflate(nowrap = true)
        }
        return String(inflated, StandardCharsets.UTF_8)
    }

    private fun httpRequest(
        method: String,
        url: String,
        body: String?,
        options: JSONObject?,
        asBytes: Boolean,
        fullResponse: Boolean,
    ): String {
        val parsed = URL(url)
        val scheme = parsed.protocol.lowercase(Locale.ROOT)
        require(scheme == "http" || scheme == "https") { "Unsupported URL scheme: $scheme" }

        val conn = (parsed.openConnection() as HttpURLConnection).apply {
            requestMethod = method
            instanceFollowRedirects = options?.optBoolean("followRedirects", true) ?: true
            connectTimeout = options?.optInt("connectTimeoutMs", 15_000)?.coerceIn(1_000, 30_000) ?: 15_000
            readTimeout = options?.optInt("readTimeoutMs", 20_000)?.coerceIn(1_000, 30_000) ?: 20_000
            setRequestProperty("Accept-Encoding", "gzip")
            setRequestProperty("User-Agent", "Lyrico/$appVersionName")
            val headers = options?.optJSONObject("headers")
            if (headers != null) {
                val keys = headers.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    setRequestProperty(k, headers.optString(k))
                }
            }
            val contentType = options?.optString("contentType", "") ?: ""
            if (contentType.isNotEmpty()) {
                setRequestProperty("Content-Type", contentType)
            }
            if (method == "POST") {
                doOutput = true
                if (getRequestProperty("Content-Type").isNullOrBlank()) {
                    setRequestProperty("Content-Type", "application/json; charset=utf-8")
                }
            }
        }

        try {
            if (method == "POST" && body != null) {
                conn.outputStream.use { out ->
                    out.write(body.toByteArray(StandardCharsets.UTF_8))
                }
            }
            val statusCode = conn.responseCode
            val rawStream: InputStream? = if (statusCode in 200..399) conn.inputStream else conn.errorStream
            val encoding = conn.contentEncoding?.lowercase(Locale.ROOT) ?: ""
            val bytes = if (rawStream != null) {
                val stream = if (encoding.contains("gzip")) GZIPInputStream(rawStream) else rawStream
                readLimitedBytes(stream, MAX_HTTP_BYTES)
            } else {
                ByteArray(0)
            }

            if (!fullResponse) {
                return if (asBytes) {
                    Base64.encodeToString(bytes, Base64.NO_WRAP)
                } else {
                    String(bytes, StandardCharsets.UTF_8)
                }
            }

            val headersObj = JSONObject()
            for ((k, v) in conn.headerFields) {
                if (k != null && !v.isNullOrEmpty()) {
                    headersObj.put(k, v.joinToString(", "))
                    headersObj.put(k.lowercase(Locale.ROOT), v.joinToString(", "))
                }
            }
            return JSONObject().apply {
                put("code", statusCode)
                put("status", statusCode)
                put("ok", statusCode in 200..299)
                put("headers", headersObj)
                if (asBytes) {
                    put("bodyBase64", Base64.encodeToString(bytes, Base64.NO_WRAP))
                } else {
                    put("body", String(bytes, StandardCharsets.UTF_8))
                }
            }.toString()
        } finally {
            conn.disconnect()
        }
    }

    private fun readLimitedBytes(input: InputStream, limit: Int): ByteArray {
        input.use { stream ->
            val out = ByteArrayOutputStream()
            val buf = ByteArray(8192)
            var total = 0
            while (true) {
                val n = stream.read(buf)
                if (n <= 0) break
                total += n
                if (total > limit) throw IllegalStateException("HTTP response exceeds 8 MiB limit")
                out.write(buf, 0, n)
            }
            return out.toByteArray()
        }
    }

    private fun parseXmlDoc(xml: String): Document? {
        if (xml.isBlank()) return null
        return try {
            val factory = DocumentBuilderFactory.newInstance().apply {
                isNamespaceAware = false
                setFeature("http://apache.org/xml/features/disallow-doctype-decl", false)
            }
            factory.newDocumentBuilder().parse(InputSource(StringReader(xml)))
        } catch (_: Throwable) {
            null
        }
    }

    private fun xmlGetRootAttributes(xml: String): String {
        val doc = parseXmlDoc(xml) ?: return "{}"
        val root = doc.documentElement ?: return "{}"
        val obj = JSONObject()
        val attrs = root.attributes
        for (i in 0 until attrs.length) {
            val item = attrs.item(i)
            obj.put(item.nodeName, item.nodeValue ?: "")
        }
        return obj.toString()
    }

    private fun elementMatchesQuery(el: Element, query: JSONObject?): Boolean {
        if (query == null) return true
        val tag = query.optString("tag", "")
        if (tag.isNotEmpty() && el.tagName != tag && el.tagName.substringAfter(':') != tag) {
            return false
        }
        val attrs = query.optJSONObject("attrs")
        if (attrs != null) {
            val keys = attrs.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                val expected = attrs.optString(k)
                if (el.getAttribute(k) != expected) return false
            }
        }
        return true
    }

    private fun xmlFindElements(xml: String, query: JSONObject?): String {
        val doc = parseXmlDoc(xml) ?: return "[]"
        val results = JSONArray()
        fun walk(node: Node) {
            if (node is Element) {
                if (elementMatchesQuery(node, query)) {
                    val attrsObj = JSONObject()
                    val attrs = node.attributes
                    for (i in 0 until attrs.length) {
                        val a = attrs.item(i)
                        attrsObj.put(a.nodeName, a.nodeValue ?: "")
                    }
                    results.put(
                        JSONObject().apply {
                            put("tag", node.tagName)
                            put("text", node.textContent ?: "")
                            put("attrs", attrsObj)
                        }
                    )
                }
            }
            val children = node.childNodes
            for (i in 0 until children.length) {
                walk(children.item(i))
            }
        }
        walk(doc.documentElement)
        return results.toString()
    }

    private fun xmlReplaceChildrenByAttr(xml: String, options: JSONObject?): String {
        if (options == null) return xml
        val targetTag = options.optString("targetTag", "")
        val keyAttr = options.optString("keyAttr", "")
        if (targetTag.isEmpty() || keyAttr.isEmpty()) return xml
        val doc = parseXmlDoc(xml) ?: return xml
        val replacements = options.optJSONObject("replacements") ?: JSONObject()
        val rootAttrs = options.optJSONObject("rootAttributes")
        if (rootAttrs != null) {
            val keys = rootAttrs.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                doc.documentElement.setAttribute(k, rootAttrs.optString(k))
            }
        }
        val nodes = doc.getElementsByTagName(targetTag)
        for (i in 0 until nodes.length) {
            val el = nodes.item(i) as? Element ?: continue
            val key = el.getAttribute(keyAttr)
            if (key.isNotEmpty() && replacements.has(key)) {
                val rep = replacements.optJSONObject(key) ?: continue
                while (el.firstChild != null) el.removeChild(el.firstChild)
                el.textContent = rep.optString("value", "")
            }
        }
        return serializeXmlDoc(doc)
    }

    private fun xmlRemoveElements(xml: String, query: JSONObject?): String {
        val doc = parseXmlDoc(xml) ?: return xml
        val root = doc.documentElement ?: return xml
        val toRemove = mutableListOf<Element>()
        fun walk(node: Node) {
            if (node is Element && node !== root && elementMatchesQuery(node, query)) {
                toRemove.add(node)
                return
            }
            val children = node.childNodes
            for (i in 0 until children.length) {
                walk(children.item(i))
            }
        }
        walk(root)
        for (el in toRemove) {
            el.parentNode?.removeChild(el)
        }
        return serializeXmlDoc(doc)
    }

    private fun serializeXmlDoc(doc: Document): String {
        val transformer = TransformerFactory.newInstance().newTransformer().apply {
            setOutputProperty(OutputKeys.OMIT_XML_DECLARATION, "yes")
        }
        val writer = StringWriter()
        transformer.transform(DOMSource(doc), StreamResult(writer))
        return writer.toString()
    }
}
