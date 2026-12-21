package io.github.jonnyli21.cameraremote

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import java.io.IOException
import java.io.InputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.cert.X509Certificate
import java.util.Base64
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLException
import javax.net.ssl.SSLServerSocket
import javax.net.ssl.SSLSocket
import kotlin.concurrent.thread
import org.json.JSONObject

internal class WifiSnapshot(
    address: InetAddress,
    hostname: String,
    tls: SSLContext,
    private val requestFrame: ((LivePreviewFrame?) -> Unit) -> Unit,
    private val cancelFrame: () -> Unit,
    private val onExpired: () -> Unit,
) {
    private val handler = Handler(Looper.getMainLooper())
    private val token = Base64.getUrlEncoder().withoutPadding().encodeToString(ByteArray(32).also {
        SecureRandom().nextBytes(it)
    })
    private val expires = SystemClock.elapsedRealtime() + SESSION_MS
    private val listener = (tls.serverSocketFactory.createServerSocket() as SSLServerSocket).apply {
        try {
            enabledProtocols = supportedProtocols.filter { it == "TLSv1.2" || it == "TLSv1.3" }.toTypedArray()
            bind(InetSocketAddress(address, PORT))
        } catch (error: Exception) {
            close()
            throw error
        }
    }
    private val lock = Any()
    private var client: Socket? = null
    private var delivered = false
    private val expire = Runnable { onExpired() }
    private val url = "https://$hostname:$PORT"

    fun grant(): String? {
        val seconds = (expires - SystemClock.elapsedRealtime()) / 1000
        return synchronized(lock) {
            if (listener.isClosed || delivered || seconds <= 0) null else "1:wifi-snapshot:$url|$token|$seconds"
        }
    }

    init {
        handler.postDelayed(expire, SESSION_MS)
        Log.i(TAG, "snapshot event=listening")
        thread(name = "wifi-snapshot", isDaemon = true) {
            var connection = 0
            while (!listener.isClosed) {
                var stage = "accept"
                try {
                    (listener.accept() as SSLSocket).use { socket ->
                        synchronized(lock) {
                            if (listener.isClosed) return@thread
                            client = socket
                        }
                        try {
                            stage = "close"
                            serve(socket, ++connection)
                        } finally {
                            synchronized(lock) { client = null }
                        }
                    }
                } catch (error: IOException) {
                    logFailure(connection, stage, error)
                }
            }
        }
    }

    fun stop(reason: String) {
        handler.removeCallbacksAndMessages(null)
        synchronized(lock) {
            runCatching { listener.close() }
            runCatching { client?.close() }
        }
        cancelFrame()
        Log.i(TAG, "snapshot event=stopped reason=$reason")
    }

    private fun serve(socket: SSLSocket, connection: Int) {
        Log.i(TAG, "snapshot event=accepted connection=$connection handshake_timeout_ms=$HANDSHAKE_TIMEOUT_MS")
        val handshakeStarted = SystemClock.elapsedRealtime()
        try {
            socket.soTimeout = HANDSHAKE_TIMEOUT_MS
            socket.startHandshake()
        } catch (error: IOException) {
            logFailure(connection, "tls_handshake", error)
            return
        }
        Log.i(TAG, "snapshot event=tls_ready connection=$connection protocol=${socket.session.protocol}" +
            " elapsed_ms=${SystemClock.elapsedRealtime() - handshakeStarted}")
        val lines = try {
            readWifiRequest(socket).split("\r\n")
        } catch (error: IOException) {
            logFailure(connection, "http_headers", error)
            return
        }
        val id = REQUEST.matchEntire(lines.first())?.groupValues?.get(1)
        val credentials = lines.drop(1).filter { it.substringBefore(':').equals("Authorization", ignoreCase = true) }
        val credential = credentials.singleOrNull()?.substringAfter(':')?.trim().orEmpty()
        val authorized = MessageDigest.isEqual("Bearer $token".toByteArray(), credential.toByteArray())
        val body = JSONObject()
        if (id != null) body.put("id", id)
        val status = when {
            id == null -> "400 Bad Request"
            !authorized -> "401 Unauthorized"
            delivered || !isActive() -> "410 Gone"
            else -> {
                val frame = fetchFrame()
                if (frame == null) {
                    "503 Service Unavailable"
                } else {
                    body.put("width", frame.width).put("height", frame.height)
                        .put("checksum", frame.checksum()).put("pixels", frame.encode())
                    "200 OK"
                }
            }
        }
        if (!isActive()) return
        try {
            writeWifiResponse(socket, status, body)
        } catch (error: IOException) {
            logFailure(connection, "http_response", error)
            return
        }
        if (status.startsWith("200")) synchronized(lock) { delivered = true }
        Log.i(TAG, "snapshot event=response connection=$connection id=$id code=${status.take(3)}" +
            " width=${body.optInt("width")} height=${body.optInt("height")} checksum=${body.optInt("checksum")}")
    }

    private fun logFailure(connection: Int, stage: String, error: IOException) {
        if (listener.isClosed) return
        // Provider messages can contain endpoint details. Record only known protocol error names.
        val reason = if (error is SSLException) TLS_REASON.find(error.message.orEmpty())?.value else null
        val detail = reason?.let { " tls_reason=$it" }.orEmpty()
        Log.i(TAG, "snapshot event=connection_failed connection=$connection stage=$stage " +
            "type=${error.javaClass.simpleName}$detail")
    }

    private fun isActive() = !listener.isClosed && SystemClock.elapsedRealtime() < expires

    private fun fetchFrame(): LivePreviewFrame? {
        val result = CompletableFuture<LivePreviewFrame?>()
        handler.post {
            if (isActive() && !result.isDone) requestFrame { result.complete(it) }
            else result.complete(null)
        }
        return try {
            result.get(3000, TimeUnit.MILLISECONDS)
        } catch (_: TimeoutException) {
            result.complete(null)
            // This message precedes any subsequent request on the same handler.
            handler.post { if (isActive()) cancelFrame() }
            null
        }
    }

    companion object {
        private const val PORT = 18766
        private const val HANDSHAKE_TIMEOUT_MS = 8000
        private const val SESSION_MS = 120_000L
        private const val TAG = "CameraRemoteWifi"
        private val TLS_REASON = Regex(
            "\\b(?:(?:TLSV1|SSLV3)_ALERT_(?:UNKNOWN_CA|BAD_CERTIFICATE|CERTIFICATE_(?:UNKNOWN|EXPIRED)|" +
                "UNSUPPORTED_CERTIFICATE|PROTOCOL_VERSION|HANDSHAKE_FAILURE|INTERNAL_ERROR)|" +
                "NO_SHARED_CIPHER|UNSUPPORTED_PROTOCOL|WRONG_VERSION_NUMBER)\\b",
            RegexOption.IGNORE_CASE,
        )
        private val REQUEST = Regex("GET /snapshot\\?id=([0-9-]{1,48}) HTTP/1\\.[01]")
        private val HOSTNAME = Regex("[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*")

        fun tls(input: InputStream, password: CharArray, hostname: String): SSLContext {
            require(hostname.length <= 253 && HOSTNAME.matches(hostname))
            val keys = KeyStore.getInstance("PKCS12").apply { load(input, password) }
            val alias = keys.aliases().toList().filter { keys.isKeyEntry(it) }.single()
            val certificate = keys.getCertificate(alias) as X509Certificate
            certificate.checkValidity()
            val names = certificate.subjectAlternativeNames.orEmpty()
            require(names.any { it[0] == 2 && hostname.equals(it[1] as? String, ignoreCase = true) })
            val managers = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm())
            managers.init(keys, password)
            return SSLContext.getInstance("TLS").apply { init(managers.keyManagers, null, null) }
        }
    }
}
