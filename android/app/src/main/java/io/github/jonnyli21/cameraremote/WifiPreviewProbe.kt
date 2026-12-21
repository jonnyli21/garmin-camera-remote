package io.github.jonnyli21.cameraremote

import android.os.SystemClock
import android.util.Log
import java.io.IOException
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketException
import java.util.Base64
import kotlin.concurrent.thread
import org.json.JSONObject

internal class WifiPreviewProbe(address: InetAddress) {
    val url = "http://${address.hostAddress}:$PORT"
    private val listener = ServerSocket().apply {
        try {
            reuseAddress = true
            bind(InetSocketAddress(address, PORT))
        } catch (error: IOException) {
            Log.i(TAG, "event=bind_failed url=$url type=${error.javaClass.simpleName}")
            close()
            throw error
        }
    }

    init {
        val interfaceName = try {
            NetworkInterface.getByInetAddress(address)?.name
        } catch (_: SocketException) {
            null
        }
        Log.i(TAG, "event=listening url=$url interface=$interfaceName")
        thread(name = "wifi-preview-probe", isDaemon = true) {
            var connectionId = 0
            while (!listener.isClosed) {
                try {
                    listener.accept().use { socket ->
                        serve(socket, ++connectionId)
                    }
                } catch (error: IOException) {
                    if (!listener.isClosed) Log.i(TAG, "event=accept_error type=${error.javaClass.simpleName}")
                }
            }
        }
    }

    fun stop(reason: String) {
        listener.close()
        Log.i(TAG, "event=stopped url=$url reason=$reason")
    }

    private fun serve(socket: Socket, connectionId: Int) {
        if (listener.isClosed) return
        val started = SystemClock.elapsedRealtime()
        val connection = "connection=$connectionId peer=${socket.inetAddress.hostAddress} peer_port=${socket.port}"
        Log.i(TAG, "event=accepted $connection")
        val request = try {
            readWifiRequest(socket)
        } catch (error: IOException) {
            Log.i(TAG, "event=read_error $connection type=${error.javaClass.simpleName} " +
                "elapsed_ms=${SystemClock.elapsedRealtime() - started}")
            return
        }
        val match = REQUEST.matchEntire(request.substringBefore("\r\n"))
        val route = match?.groupValues?.get(1)
        val id = match?.groupValues?.get(2)
        Log.i(TAG, "event=request $connection id=$id route=$route valid=${match != null}")
        val json = JSONObject()
        val status = if (id == null) "400 Bad Request" else "200 OK"
        var checksum = 0
        if (id != null) {
            json.put("id", id)
            if (route == "frame") {
                val sequence = id.split('-', limit = 3).getOrNull(2)?.toIntOrNull() ?: 0
                val packed = ByteArray(768) { index ->
                    val x = index % 12
                    val y = index / 12
                    val shade = when {
                        y < 16 && x < 3 && sequence % 2 != 0 -> 3
                        y < 32 -> x / 3
                        else -> ((x / 3 + y / 8) % 2) * 3
                    }
                    (shade * 0x55).toByte()
                }
                checksum = packed.sumOf { it.toInt() and 255 }
                json.put("width", 48).put("height", 64).put("checksum", checksum)
                    .put("pixels", Base64.getEncoder().encodeToString(packed))
            }
        }
        val bytes: Int
        try {
            bytes = writeWifiResponse(socket, status, json)
        } catch (error: IOException) {
            Log.i(TAG, "event=write_error $connection id=$id route=$route type=${error.javaClass.simpleName} " +
                "elapsed_ms=${SystemClock.elapsedRealtime() - started}")
            return
        }
        Log.i(TAG, "event=response id=$id route=$route code=${status.take(3)} " +
            "$connection bytes=$bytes checksum=$checksum elapsed_ms=${SystemClock.elapsedRealtime() - started}")
    }

    companion object {
        private const val PORT = 18765
        private const val TAG = "CameraRemoteWifi"
        private val REQUEST = Regex("GET /(health|frame)\\?id=([0-9-]{1,48}) HTTP/1\\.[01]")

        fun addresses(loopback: Boolean): List<InetAddress> {
            if (loopback) return listOf(InetAddress.getByName("127.0.0.1"))
            return NetworkInterface.getNetworkInterfaces().toList()
                .filter { it.isUp }
                .flatMap { it.inetAddresses.toList() }
                .filter { it is Inet4Address && it.isSiteLocalAddress }
        }
    }
}

internal fun readWifiRequest(socket: Socket): String {
    val input = socket.getInputStream().buffered()
    val deadline = SystemClock.elapsedRealtime() + 2000
    val request = StringBuilder()
    while (request.length < 8192) {
        socket.soTimeout = (deadline - SystemClock.elapsedRealtime()).coerceAtLeast(1).toInt()
        val next = input.read()
        if (next == -1 || SystemClock.elapsedRealtime() >= deadline) break
        request.append(next.toChar())
        if (request.endsWith("\r\n\r\n")) return request.toString()
    }
    throw IOException("Incomplete HTTP header")
}

internal fun writeWifiResponse(socket: Socket, status: String, json: JSONObject): Int {
    val body = json.toString().toByteArray(Charsets.UTF_8)
    val header = "HTTP/1.1 $status\r\nContent-Type: application/json\r\n" +
        "Cache-Control: no-store\r\nContent-Length: ${body.size}\r\nConnection: close\r\n\r\n"
    socket.getOutputStream().apply {
        write(header.toByteArray(Charsets.US_ASCII))
        write(body)
        flush()
    }
    return body.size
}
