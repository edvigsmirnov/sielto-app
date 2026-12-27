package dev.edvig.sielto

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.ViewTreeObserver
import android.view.WindowManager
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.renderer.FlutterUiDisplayListener
import io.flutter.plugin.common.MethodChannel
import java.io.DataInputStream
import java.io.EOFException
import java.io.File

// A FragmentActivity for local_auth's biometric prompt.
class MainActivity : FlutterFragmentActivity(), FlutterUiDisplayListener {
    private var flutterDrawn = false

    // The system "save as" dialog. The bytes wait in a file: Android can end
    // this process while the dialog is open, and still delivers the answer to
    // the next one, which then has no Dart call to reply to.
    private var pendingSave: MethodChannel.Result? = null
    private val pendingBytes get() = File(cacheDir, "pending_save")
    private val createDocument =
        registerForActivityResult(
            ActivityResultContracts.CreateDocument("application/octet-stream"),
        ) { uri ->
            val result = pendingSave
            pendingSave = null
            try {
                if (uri != null) {
                    // Without "t" the end of a longer, overwritten file stays.
                    contentResolver.openOutputStream(uri, "wt")!!.use { out ->
                        pendingBytes.inputStream().use { it.copyTo(out) }
                    }
                }
                result?.success(uri != null)
            } catch (e: Exception) {
                result?.error("write", e.message, null)
            } finally {
                pendingBytes.delete()
            }
        }

    // The system "open" dialog. It cannot show only backups, so a file is read
    // into memory only when it starts with the signature of one.
    private var pendingOpen: MethodChannel.Result? = null
    private var signature = ByteArray(0)
    private val openDocument =
        registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
            val result = pendingOpen
            pendingOpen = null
            try {
                result?.success(uri?.let { readSigned(it) })
            } catch (e: Exception) {
                result?.error("read", e.message, null)
            }
        }

    // Empty for a file without the signature.
    private fun readSigned(uri: Uri): ByteArray =
        contentResolver.openInputStream(uri)!!.use { input ->
            val start = ByteArray(signature.size)
            try {
                DataInputStream(input).readFully(start)
            } catch (e: EOFException) {
                return ByteArray(0)
            }
            if (start.contentEquals(signature)) start + input.readBytes() else ByteArray(0)
        }

    // Holds the system splash until Flutter has drawn its first frame, which
    // repeats the splash, so the handoff is invisible instead of fading to a
    // bare background first.
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Secure until Dart reads the setting, so the first recents
        // thumbnail is blank too.
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        // No fade-out: the curtain underneath draws the same icon.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { it.remove() }
        }
        val content = findViewById<View>(android.R.id.content)
        content.viewTreeObserver.addOnPreDrawListener(
            object : ViewTreeObserver.OnPreDrawListener {
                override fun onPreDraw(): Boolean {
                    if (!flutterDrawn) return false
                    content.viewTreeObserver.removeOnPreDrawListener(this)
                    return true
                }
            },
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "sielto/window")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSecure" -> {
                        if (call.arguments as Boolean) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                        result.success(null)
                    }
                    "saveFile" -> {
                        pendingSave?.success(false)
                        pendingSave = result
                        pendingBytes.writeBytes(call.argument<ByteArray>("bytes")!!)
                        createDocument.launch(call.argument<String>("name"))
                    }
                    "openFile" -> {
                        pendingOpen?.success(null)
                        pendingOpen = result
                        signature = call.arguments as ByteArray
                        openDocument.launch(arrayOf("*/*"))
                    }
                    "deviceName" -> {
                        val model = Build.MODEL
                        val maker = Build.MANUFACTURER.replaceFirstChar { it.uppercase() }
                        result.success(if (model.startsWith(maker, true)) model else "$maker $model")
                    }
                    "installApk" -> {
                        val uri = FileProvider.getUriForFile(
                            this,
                            "$packageName.updates",
                            File(call.arguments as String),
                        )
                        startActivity(
                            Intent(Intent.ACTION_VIEW)
                                .setDataAndType(uri, "application/vnd.android.package-archive")
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onFlutterUiDisplayed() {
        flutterDrawn = true
        findViewById<View>(android.R.id.content).invalidate()
    }

    override fun onFlutterUiNoLongerDisplayed() {}
}
