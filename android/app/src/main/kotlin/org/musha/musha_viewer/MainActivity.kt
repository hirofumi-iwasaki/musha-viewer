package org.musha.musha_viewer

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import java.util.UUID

/**
 * Storage Access Framework access for the viewer.
 *
 * Files are opened read-only through content:// URIs (the app never asks for
 * broad storage permissions). Previous/next navigation needs a folder (tree)
 * grant, which is persisted across launches, like bookmarks on Apple
 * platforms. Granting a parent folder covers the folders inside it.
 */
class MainActivity : FlutterActivity() {
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var pendingDocument: Uri? = null
    private data class TreeCandidate(val token: String, val tree: Uri, val prepared: Boolean = false)
    private var candidate: TreeCandidate? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "musha_viewer/folder_access").setMethodCallHandler(::onFolderCall)
        MethodChannel(messenger, "musha_viewer/content").setMethodCallHandler(::onContentCall)
    }

    override fun onDestroy() {
        io.shutdown()
        super.onDestroy()
    }

    // region Pickers

    private fun onFolderCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "restore" -> result.success(
                contentResolver.persistedUriPermissions.filter { it.isReadPermission }
                    .map { it.uri.toString() },
            )
            "openFile" -> {
                if (!beginPick(result)) return
                val extensions = call.argument<List<String>>("extensions") ?: emptyList()
                val types = extensions.mapNotNull {
                    MimeTypeMap.getSingleton().getMimeTypeFromExtension(it.lowercase())
                }.distinct()
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    // DNG/NEF/PSD often have no image MIME type, so they are
                    // matched by extension in Dart and allowed here generally.
                    putExtra(Intent.EXTRA_MIME_TYPES, (types + "image/*" + "application/octet-stream").distinct().toTypedArray())
                }
                startActivityForResult(intent, PICK_FILE)
            }
            "request" -> {
                if (!beginPick(result)) return
                val document = call.argument<String>("initialDirectory")?.let(Uri::parse)
                pendingDocument = document
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                    if (document != null) putExtra(DocumentsContract.EXTRA_INITIAL_URI, document)
                }
                startActivityForResult(intent, PICK_TREE)
            }
            "finishFolderAccess" -> {
                val token = call.argument<String>("token")
                val accept = call.argument<Boolean>("accept") == true
                val selected = candidate?.takeIf { it.token == token }
                if (selected == null || !accept) {
                    if (selected != null) candidate = null
                    result.success(false)
                } else if (!selected.prepared) {
                    // The provider has verified the parent on the worker thread.
                    // Hold only the temporary grant until Dart confirms again.
                    candidate = selected.copy(prepared = true)
                    result.success(true)
                } else {
                    candidate = null
                    val persisted = try {
                        contentResolver.takePersistableUriPermission(
                            selected.tree, Intent.FLAG_GRANT_READ_URI_PERMISSION,
                        )
                        contentResolver.persistedUriPermissions.any {
                            it.uri == selected.tree && it.isReadPermission
                        }
                    } catch (_: SecurityException) {
                        false
                    }
                    if (persisted) {
                        try { trimPersistedTrees(selected.tree) } catch (_: SecurityException) { }
                    }
                    result.success(persisted)
                }
            }
            "isAvailableOffline" -> result.success(true)
            else -> result.notImplemented()
        }
    }

    private fun beginPick(result: MethodChannel.Result): Boolean {
        if (pending != null) {
            result.error("busy", "A picker is already open", null)
            return false
        }
        pending = result
        return true
    }

    @Deprecated("Uses the FlutterActivity result callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != PICK_FILE && requestCode != PICK_TREE) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pending ?: return
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pendingDocument = null
            result.success(null)
            return
        }
        if (requestCode == PICK_FILE) {
            result.success(uri.toString())
            return
        }
        val document = pendingDocument
        pendingDocument = null
        candidate = null
        if (document == null) {
            result.success(null)
            return
        }
        background(result) {
            if (try { treeFolderFor(document, uri) == null } catch (_: Exception) { true }) {
                null
            } else {
                val selected = TreeCandidate(UUID.randomUUID().toString(), uri)
                // Method channel calls and this completion are serialized on the
                // main thread; publish the candidate before returning its token.
                selected
            }
        }
    }

    /** Keeps the number of persisted grants below the platform limit. */
    private fun trimPersistedTrees(keep: Uri) {
        val grants = contentResolver.persistedUriPermissions
            .filter { it.isReadPermission && DocumentsContract.isTreeUri(it.uri) }
            .sortedBy { it.persistedTime }
        val excess = grants.size - MAX_TREES
        for (grant in grants.filter { it.uri != keep }.take(maxOf(0, excess))) {
            contentResolver.releasePersistableUriPermission(grant.uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
    }

    // endregion

    // region Content access

    private fun onContentCall(call: MethodCall, result: MethodChannel.Result) {
        val uri = call.argument<String>("uri")?.let(Uri::parse)
        if (uri == null) {
            result.error("invalid", "Missing uri", null)
            return
        }
        background(result) {
            when (call.method) {
                "stat" -> stat(uri)
                "read" -> read(uri, call.argument<Number>("offset")!!.toLong(), call.argument<Int>("count")!!)
                "siblings" -> siblings(uri)
                else -> NotImplemented
            }
        }
    }

    private object NotImplemented

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        io.execute {
            val outcome = try {
                Result.success(work())
            } catch (error: Exception) {
                Result.failure(error)
            }
            main.post {
                outcome.fold(
                    {
                        if (it is TreeCandidate) {
                            candidate = it
                            result.success(it.token)
                        } else if (it === NotImplemented) result.notImplemented() else result.success(it)
                    },
                    {
                        val code = if (it is SecurityException) "folder_denied" else "content_error"
                        result.error(code, it.message ?: it.toString(), null)
                    },
                )
            }
        }
    }

    private fun stat(uri: Uri): Map<String, Any?> {
        var name: String? = null
        var size: Long? = null
        var modified: Long? = null
        var isDirectory = false
        contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME).takeIf { it >= 0 }
                    ?.let { if (!cursor.isNull(it)) name = cursor.getString(it) }
                cursor.getColumnIndex(OpenableColumns.SIZE).takeIf { it >= 0 }
                    ?.let { if (!cursor.isNull(it)) size = cursor.getLong(it) }
                cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED).takeIf { it >= 0 }
                    ?.let { if (!cursor.isNull(it)) modified = cursor.getLong(it) }
                cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE).takeIf { it >= 0 }
                    ?.let { isDirectory = cursor.getString(it) == DocumentsContract.Document.MIME_TYPE_DIR }
            }
        } ?: throw IllegalStateException("The document is not available")
        if (size == null) {
            contentResolver.openFileDescriptor(uri, "r")?.use { size = it.statSize }
        }
        return mapOf("name" to name, "size" to size, "modified" to modified, "isFile" to !isDirectory)
    }

    private fun read(uri: Uri, offset: Long, count: Int): ByteArray {
        require(offset >= 0 && count in 0..MAX_READ) { "Invalid range" }
        val descriptor = contentResolver.openFileDescriptor(uri, "r")
            ?: throw IllegalStateException("The document cannot be opened")
        descriptor.use {
            FileInputStream(it.fileDescriptor).channel.use { channel ->
                val buffer = ByteBuffer.allocate(count)
                var position = offset
                while (buffer.hasRemaining()) {
                    val read = channel.read(buffer, position)
                    if (read <= 0) break
                    position += read
                }
                return buffer.array().copyOf(buffer.position())
            }
        }
    }

    /** Resolve a parent only from provider-supplied IDs, then verify that the
     * original document is an immediate child. Document IDs are opaque. */
    private fun treeFolderFor(document: Uri, tree: Uri): String? {
        if (document.authority != tree.authority || !DocumentsContract.isTreeUri(tree)) return null
        val documentId = try {
            DocumentsContract.getDocumentId(document)
        } catch (_: IllegalArgumentException) {
            return null
        }
        val treeId = try {
            DocumentsContract.getTreeDocumentId(tree)
        } catch (_: IllegalArgumentException) {
            return null
        }
        // Directly selected parents work even for providers without findDocumentPath.
        if (hasChild(tree, treeId, documentId)) return treeId
        // Some providers can resolve a parent under an already granted ancestor.
        // Never infer ancestry from a document ID's spelling.
        val path = try {
            DocumentsContract.findDocumentPath(
                contentResolver, DocumentsContract.buildDocumentUriUsingTree(tree, documentId),
            )?.path
        } catch (_: Exception) {
            null
        } ?: return null
        val rootIndex = path.indexOf(treeId)
        if (rootIndex < 0 || path.lastOrNull() != documentId || path.size - rootIndex < 2) return null
        val parentId = path[path.size - 2]
        return if (hasChild(tree, parentId, documentId)) parentId else null
    }

    private fun hasChild(tree: Uri, folderId: String, documentId: String): Boolean {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, folderId)
        return contentResolver.query(
            children, arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID), null, null, null,
        )?.use { cursor ->
            var found = false
            while (cursor.moveToNext()) {
                if (cursor.getString(0) == documentId) {
                    if (found) return@use false
                    found = true
                }
            }
            found
        } ?: false
    }

    private fun siblings(uri: Uri): List<Map<String, String>> {
        val documentId = DocumentsContract.getDocumentId(uri)
        for (grant in contentResolver.persistedUriPermissions) {
            if (!grant.isReadPermission || !DocumentsContract.isTreeUri(grant.uri)) continue
            val folderId = try {
                treeFolderFor(uri, grant.uri)
            } catch (_: SecurityException) {
                null
            } ?: continue
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(grant.uri, folderId)
            val entries = mutableListOf<Map<String, String>>()
            contentResolver.query(
                children,
                arrayOf(
                    DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                    DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                    DocumentsContract.Document.COLUMN_MIME_TYPE,
                ),
                null, null, null,
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    if (cursor.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR) continue
                    val id = cursor.getString(0)
                    val name = cursor.getString(1) ?: continue
                    // The opened document keeps its own URI so it is found in
                    // the list; the others are reached through the tree grant.
                    val child = if (id == documentId) uri else DocumentsContract.buildDocumentUriUsingTree(grant.uri, id)
                    entries.add(mapOf("id" to child.toString(), "name" to name))
                }
            } ?: continue
            if (entries.count { it["id"] == uri.toString() } == 1) return entries
        }
        throw SecurityException("No folder permission covers this document")
    }

    // endregion

    companion object {
        private const val PICK_FILE = 0x4d01
        private const val PICK_TREE = 0x4d02
        private const val MAX_TREES = 100
        private const val MAX_READ = 8 * 1024 * 1024
    }
}
