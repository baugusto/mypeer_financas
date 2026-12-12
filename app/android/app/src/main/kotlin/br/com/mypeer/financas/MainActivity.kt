package br.com.mypeer.financas

import android.os.Bundle
import android.net.Uri
import android.provider.OpenableColumns
import android.view.WindowManager
import androidx.activity.result.contract.ActivityResultContracts
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.Locale

class MainActivity : FlutterFragmentActivity() {
    private var pendingStatement: MethodChannel.Result? = null
    private val statementPicker = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        val result = pendingStatement ?: return@registerForActivityResult
        if (uri == null) {
            pendingStatement = null
            result.success(null)
        } else {
            Thread {
                try {
                    val statement = readStatement(uri)
                    finishStatement { result.success(statement) }
                } catch (failure: StatementFailure) {
                    finishStatement { result.error(failure.code, null, null) }
                } catch (_: Exception) {
                    finishStatement { result.error("file", null, null) }
                }
            }.start()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "br.com.mypeer.financas/vault")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "vaultDirectory" -> result.success(noBackupFilesDir.absolutePath)
                    "pickStatement" -> {
                        if (pendingStatement != null) {
                            result.error("busy", null, null)
                        } else {
                            pendingStatement = result
                            try {
                                statementPicker.launch(arrayOf("*/*"))
                            } catch (_: Exception) {
                                pendingStatement = null
                                result.error("file", null, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun finishStatement(complete: () -> Unit) = runOnUiThread {
        pendingStatement = null
        complete()
    }

    private fun readStatement(uri: Uri): Map<String, Any> {
        if (uri.scheme != "content") throw StatementFailure("file")
        val metadata = contentResolver.query(
            uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val name = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val size = cursor.getColumnIndex(OpenableColumns.SIZE)
                Pair(
                    if (name >= 0 && !cursor.isNull(name)) cursor.getString(name) else "",
                    if (size >= 0 && !cursor.isNull(size)) cursor.getLong(size) else null,
                )
            } else null
        } ?: throw StatementFailure("file")
        val extension = metadata.first.substringAfterLast('.', "").lowercase(Locale.ROOT)
        val limit = when (extension) {
            "csv", "ofx" -> 2 * 1024 * 1024
            "xlsx" -> 8 * 1024 * 1024
            "pdf" -> 10 * 1024 * 1024
            else -> throw StatementFailure("format")
        }
        if ((metadata.second ?: 0) > limit) throw StatementFailure("size")
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(64 * 1024)
        contentResolver.openInputStream(uri)?.use { input ->
            while (true) {
                val count = input.read(buffer)
                if (count <= 0) break
                if (count > limit - output.size()) throw StatementFailure("size")
                output.write(buffer, 0, count)
            }
        } ?: throw IOException()
        if (output.size() == 0) throw StatementFailure("size")
        return mapOf("extension" to extension, "bytes" to output.toByteArray())
    }

    private class StatementFailure(val code: String) : IOException()
}
