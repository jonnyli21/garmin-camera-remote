package io.github.jonnyli21.cameraremote

import android.content.Context
import android.net.Uri
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.io.IOException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONObject

internal data class WifiSnapshotSettings(
    val hostname: String = "",
    val certificate: Uri? = null,
    val password: String = "",
    val updateGoIp: Boolean = false,
    val goIpUsername: String = "",
    val goIpPassword: String = "",
)

internal class WifiSnapshotSettingsStore(context: Context) {
    private val file = AtomicFile(File(context.noBackupFilesDir, "wifi-snapshot-settings"))

    fun load(): WifiSnapshotSettings {
        if (!file.baseFile.exists()) return WifiSnapshotSettings()
        val bytes = file.readFully()
        if (bytes.size <= IV_BYTES) throw IOException("Incomplete snapshot settings")
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, keyStore().getKey(KEY_ALIAS, null),
            GCMParameterSpec(128, bytes, 0, IV_BYTES))
        val values = JSONObject(cipher.doFinal(bytes, IV_BYTES, bytes.size - IV_BYTES).decodeToString())
        return WifiSnapshotSettings(
            hostname = values.optString("hostname"),
            certificate = values.optString("certificate").takeIf { it.isNotEmpty() }?.let(Uri::parse),
            password = values.optString("password"),
            updateGoIp = values.optBoolean("updateGoIp"),
            goIpUsername = values.optString("goIpUsername"),
            goIpPassword = values.optString("goIpPassword"),
        )
    }

    fun save(settings: WifiSnapshotSettings) {
        val values = JSONObject().put("hostname", settings.hostname)
            .put("certificate", settings.certificate?.toString().orEmpty())
            .put("password", settings.password)
            .put("updateGoIp", settings.updateGoIp)
            .put("goIpUsername", settings.goIpUsername)
            .put("goIpPassword", settings.goIpPassword)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, encryptionKey())
        check(cipher.iv.size == IV_BYTES)
        val ciphertext = cipher.doFinal(values.toString().encodeToByteArray())
        val output = file.startWrite()
        try {
            output.write(cipher.iv)
            output.write(ciphertext)
            file.finishWrite(output)
        } catch (error: Exception) {
            file.failWrite(output)
            throw error
        }
    }

    private fun encryptionKey(): SecretKey {
        val existing = keyStore().getKey(KEY_ALIAS, null) as? SecretKey
        if (existing != null) return existing
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    private fun keyStore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    companion object {
        private const val KEY_ALIAS = "wifi-snapshot-settings"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val IV_BYTES = 12
    }
}
