package com.lucenq.tictactoe

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import java.util.concurrent.CopyOnWriteArrayList
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Non-exportable Android Keystore AES-256-GCM key (same alias and format the previous version used). */
object KeystoreWrapper : Wrapper {
    private const val ALIAS = "ttt_vault_wrap_v1"

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val kg = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        kg.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return kg.generateKey()
    }

    override fun seal(plain: ByteArray): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, key())
        return c.iv + c.doFinal(plain)
    }

    override fun open(blob: ByteArray): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, blob, 0, 12))
        return c.doFinal(blob, 12, blob.size - 12)
    }
}

/** Owns which vault (real / decoy) is open, its in-memory master key, and the PIN logic. */
object Vaults {
    private const val DEV_SALT = "ttt-dev-pin-salt"
    private const val DEV_HASH = "bR9oaA4UoFLO3YIUq9eKtWsv4J6F3rnjaxSWzakkLiw="

    lateinit var appCtx: Context
    private lateinit var root: File
    lateinit var real: Profile
    lateinit var decoy: Profile
    lateinit var guard: Guard
    lateinit var legacy: Legacy
    private lateinit var settingsFile: File

    @Volatile private var master: ByteArray? = null
    @Volatile var name: String? = null
    private var legacyKey: ByteArray? = null
    val onLock = CopyOnWriteArrayList<() -> Unit>()

    fun init(ctx: Context) {
        appCtx = ctx.applicationContext
        root = File(ctx.noBackupFilesDir, "vault2").apply { mkdirs() }
        val legacyDir = File(ctx.filesDir, "v").apply { mkdirs() }
        real = Profile(File(root, "real"), KeystoreWrapper)
        decoy = Profile(File(root, "decoy"), KeystoreWrapper)
        guard = Guard(File(root, "guard.bin"), KeystoreWrapper)
        legacy = Legacy(legacyDir, KeystoreWrapper)
        settingsFile = File(legacyDir, "cfg.bin")
    }

    val isOpen get() = master != null
    val profile: Profile get() = if (name == "decoy") decoy else real

    fun key(): ByteArray = master ?: throw IllegalStateException("Vault is locked")

    fun hasPin() = real.exists() || legacy.hasPin()

    private fun open(n: String, m: ByteArray) {
        lock()
        master = m
        name = n
    }

    @Synchronized
    fun lock() {
        master?.let { Crypto.wipe(it) }
        master = null
        name = null
        legacyKey?.let { Crypto.wipe(it) }
        legacyKey = null
        onLock.forEach { try { it() } catch (_: Throwable) {} }
    }

    private fun devOk(pin: String): Boolean {
        if (pin.length != 6) return false
        val h = Crypto.kdf(pin, DEV_SALT.toByteArray(Charsets.UTF_8), Profile.ITER)
        return MessageDigest.isEqual(h, Base64.decode(DEV_HASH, Base64.NO_WRAP))
    }

    private fun legacyPinOk(pin: String): Boolean {
        if (!legacy.hasPin()) return false
        val o = JSONObject(String(legacy.pinRecord(), Charsets.UTF_8))
        val h = Crypto.kdf(pin, Base64.decode(o.getString("s"), Base64.NO_WRAP), o.getInt("i"))
        return MessageDigest.isEqual(h, Base64.decode(o.getString("h"), Base64.NO_WRAP))
    }

    private fun result(ok: Boolean, lockMs: Long = 0L, left: Int = 0, dev: Boolean = false, profile: String? = null) =
        mapOf("ok" to ok, "lockMs" to lockMs, "left" to left, "dev" to dev, "profile" to profile,
            "legacy" to (ok && profile == "real" && legacy.present()))

    @Synchronized
    fun verify(pin: String, dev: Boolean): Map<String, Any?> {
        val now = System.currentTimeMillis()
        if (dev) {
            // Developer PIN: only from the "Forgot PIN?" screen; works during a lockout. Opens the real vault via the
            // Keystore-only recovery slot, so the owner can then set a new PIN. Never touches the decoy vault.
            if (!devOk(pin)) return result(false)
            val m = when {
                real.exists() -> real.unlockRecovery()
                legacy.present() || legacy.hasPin() -> real.create(Crypto.newId(), true)
                else -> null
            } ?: return result(false)
            guard.success()
            open("real", m)
            return result(true, dev = true, profile = "real")
        }
        val left = guard.lockLeftMs(now)
        if (left > 0) return result(false, lockMs = left)

        if (!real.exists()) {
            if (legacyPinOk(pin)) {
                // existing installation: wrap a new random master key with this PIN, then migrate the files
                val m = real.create(pin, true)
                guard.success()
                open("real", m)
                return result(true, profile = "real")
            }
            if (!legacy.hasPin()) return result(false)
        } else {
            val rm = real.unlock(pin)
            // always spend the same KDF time whether or not a decoy exists
            val dm = if (decoy.exists()) decoy.unlock(pin) else { Crypto.kdf(pin, ByteArray(16), Profile.ITER); null }
            if (rm != null) {
                dm?.let { Crypto.wipe(it) }
                guard.success()
                open("real", rm)
                return result(true, left = 5, profile = "real")
            }
            if (dm != null) {
                guard.success()
                open("decoy", dm)
                return result(true, left = 5, profile = "decoy")
            }
        }
        val (lock, tries) = guard.failure(now)
        return result(false, lockMs = lock, left = tries)
    }

    /** First PIN (no vault yet) or a PIN change of the open vault. Returns the profile name. */
    @Synchronized
    fun setPin(pin: String): String {
        val n = name
        if (n == null) {
            if (hasPin()) throw IllegalStateException("Unlock first")
            open("real", real.create(pin, true))
            return "real"
        }
        // a PIN may never be shared between the real and the decoy vault
        val other = if (n == "real") decoy else real
        if (other.exists()) other.unlock(pin)?.let { Crypto.wipe(it); throw IllegalArgumentException("PIN_IN_USE") }
        profile.rewrap(key(), pin)
        return n
    }

    fun hasDecoy() = decoy.exists()

    @Synchronized
    fun setDecoyPin(pin: String) {
        check(name == "real") { "not allowed" }
        real.unlock(pin)?.let { Crypto.wipe(it); throw IllegalArgumentException("PIN_IN_USE") }
        if (decoy.exists()) decoy.destroy()
        Crypto.wipe(decoy.create(pin, false))
    }

    @Synchronized
    fun removeDecoy() {
        check(name == "real") { "not allowed" }
        decoy.destroy()
    }

    // ---------- legacy (v1) migration ----------
    private fun lk(): ByteArray = legacyKey ?: legacy.masterKey().also { legacyKey = it }

    fun legacyIndex(): String? = if (legacy.present() && name == "real") legacy.readIndex(lk()) else null
    fun migrateBlob(id: String, hash: String?): Boolean = legacy.migrateBlob(lk(), real, key(), id, hash)
    fun finishMigration() {
        check(name == "real")
        legacy.finish()
        legacyKey?.let { Crypto.wipe(it) }
        legacyKey = null
    }

    // ---------- settings (Keystore-sealed, not vault data) ----------
    fun readSettings(): String? = if (settingsFile.exists()) String(KeystoreWrapper.open(settingsFile.readBytes()), Charsets.UTF_8) else null
    fun writeSettings(s: String) = atomicWrite(settingsFile, KeystoreWrapper.seal(s.toByteArray(Charsets.UTF_8)))
}
