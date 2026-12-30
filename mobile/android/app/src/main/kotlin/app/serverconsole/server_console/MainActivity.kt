package app.serverconsole.server_console

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null
    private var archive: ByteArray? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "server_console/blog_files")
            .setMethodCallHandler { call, result ->
                if (pending != null) {
                    result.error("busy", "请先完成上一次文件操作", null)
                    return@setMethodCallHandler
                }
                val intent = when (call.method) {
                    "pickImage" -> Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        type = "image/*"
                        putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/jpeg", "image/png", "image/webp"))
                    }
                    "saveZip" -> Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        type = "application/zip"
                        putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
                        archive = call.argument<ByteArray>("bytes")
                    }
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                pending = result
                try {
                    startActivityForResult(intent.addCategory(Intent.CATEGORY_OPENABLE), 7041)
                } catch (e: Exception) {
                    pending = null
                    archive = null
                    result.error("picker", "无法打开系统文件选择器", null)
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != 7041) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pending ?: return
        val bytes = archive
        archive = null
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        if (uri.scheme != "content") {
            result.error("uri", "请选择系统文件", null)
            return
        }
        Thread {
            try {
                if (bytes != null) {
                    requireNotNull(contentResolver.openOutputStream(uri, "wt")).use { it.write(bytes) }
                    runOnUiThread { result.success(true) }
                } else {
                    val out = ByteArrayOutputStream()
                    requireNotNull(contentResolver.openInputStream(uri)).use { input ->
                        val buffer = ByteArray(16384)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            if (out.size() + count > 8388608) {
                                runOnUiThread { result.error("size", "图片不能超过 8 MB", null) }
                                return@Thread
                            }
                            out.write(buffer, 0, count)
                        }
                    }
                    val image = out.toByteArray()
                    runOnUiThread { result.success(image) }
                }
            } catch (e: Exception) {
                runOnUiThread { result.error("file", "文件读写失败，请重试", null) }
            }
        }.start()
    }
}
