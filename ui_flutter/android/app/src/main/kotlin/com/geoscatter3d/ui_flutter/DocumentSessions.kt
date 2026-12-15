package com.geoscatter3d.ui_flutter

import java.io.File
import java.io.IOException
import java.nio.file.FileVisitResult
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.SimpleFileVisitor
import java.nio.file.attribute.BasicFileAttributes

/** 私有导入和导出缓存。仅在后台线程调用，同一进程的所有 Activity 共享一份。 */
internal class DocumentSessions {
    private val active = mutableSetOf<Path>()
    private var cleaned = false

    @Synchronized
    fun create(cacheDir: File): File {
        val root = File(cacheDir, "gs3d-imports").toPath()
        Files.createDirectories(root)
        check(!Files.isSymbolicLink(root)) { "文档缓存目录无效" }
        if (!cleaned) {
            // 上个进程可能在文件选择、读取或保存时被系统回收。
            Files.newDirectoryStream(root, "session-*").use { old ->
                for (path in old) {
                    try {
                        removeTree(path)
                    } catch (_: IOException) {
                        // 旧缓存已被系统回收或暂不可写时，新会话仍可继续。
                    }
                }
            }
            cleaned = true
        }
        val session = Files.createTempDirectory(root, "session-")
        active.add(session)
        return session.toFile()
    }

    @Synchronized
    fun release(document: File) {
        val session = document.parentFile?.toPath() ?: return
        if (session !in active) return
        if (Files.exists(session)) removeTree(session)
        active.remove(session)
    }

    // walkFileTree 默认不跟随符号链接，只清理本应用创建的会话。
    private fun removeTree(directory: Path) {
        Files.walkFileTree(directory, object : SimpleFileVisitor<Path>() {
            override fun visitFile(path: Path, attrs: BasicFileAttributes): FileVisitResult {
                Files.deleteIfExists(path)
                return FileVisitResult.CONTINUE
            }

            override fun postVisitDirectory(path: Path, error: IOException?): FileVisitResult {
                if (error != null) throw error
                Files.deleteIfExists(path)
                return FileVisitResult.CONTINUE
            }
        })
    }
}
