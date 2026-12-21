package io.github.jonnyli21.cameraremote

import android.net.Uri
import android.os.SystemClock
import java.io.IOException
import java.net.Inet4Address
import java.net.InetAddress
import java.net.URL
import java.net.UnknownHostException
import javax.net.ssl.HttpsURLConnection
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive

internal object GoIpSnapshotDns {
    private val hostnamePattern = Regex("[a-z][a-z0-9-]{0,62}\\.goip\\.de")
    private const val DNS_WAIT_MS = 60_000L
    private const val DNS_POLL_MS = 3_000L

    fun supports(hostname: String): Boolean = hostnamePattern.matches(hostname)

    suspend fun ensureAddress(settings: WifiSnapshotSettings, address: InetAddress, onUpdate: suspend () -> Unit) {
        val host = settings.hostname
        require(supports(host) && address is Inet4Address && address.isSiteLocalAddress)
        require(settings.goIpUsername.isNotBlank() && settings.goIpPassword.isNotEmpty())
        if (matches(host, address)) return

        onUpdate()
        currentCoroutineContext().ensureActive()
        val url = Uri.parse("https://www.goip.de/setip").buildUpon()
            .appendQueryParameter("username", settings.goIpUsername.trim())
            .appendQueryParameter("password", settings.goIpPassword)
            .appendQueryParameter("subdomain", host)
            .appendQueryParameter("ip", address.hostAddress)
            .appendQueryParameter("shortResponse", "true")
            .build()
        val connection = URL(url.toString()).openConnection() as HttpsURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.connectTimeout = 8_000
            connection.readTimeout = 8_000
            if (connection.responseCode !in 200..299) throw IOException("GoIP rejected the update request")
        } finally {
            connection.disconnect()
        }

        // GoIP can report application errors in a successful HTTP response. DNS is the confirmation.
        val deadline = SystemClock.elapsedRealtime() + DNS_WAIT_MS
        while (!matches(host, address)) {
            if (SystemClock.elapsedRealtime() >= deadline) throw IOException("GoIP address did not update")
            delay(DNS_POLL_MS)
        }
    }

    private fun matches(hostname: String, address: InetAddress): Boolean = try {
        InetAddress.getAllByName(hostname).filterIsInstance<Inet4Address>().distinct().singleOrNull() == address
    } catch (_: UnknownHostException) {
        false
    }
}
