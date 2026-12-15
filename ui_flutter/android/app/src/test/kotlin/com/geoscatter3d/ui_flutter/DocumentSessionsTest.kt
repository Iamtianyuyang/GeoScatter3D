package com.geoscatter3d.ui_flutter

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class DocumentSessionsTest {
    @get:Rule val directory = TemporaryFolder()

    @Test fun newProcessReclaimsOnlyOwnedSessions() {
        val cache = directory.root
        val abandoned = DocumentSessions().create(cache)
        File(abandoned, "数据包/source.gs3d").apply {
            parentFile.mkdirs()
            writeText("data")
        }
        val untouched = File(abandoned.parentFile, "persistent").apply { writeText("keep") }
        val sessions = DocumentSessions()
        val active = sessions.create(cache)
        val export = sessions.create(cache)
        assertFalse(abandoned.exists())
        assertTrue(untouched.exists())
        assertTrue(active.isDirectory)
        assertTrue(export.isDirectory)
    }

    @Test fun activeSessionsAreIsolatedAndRepeatedReleaseIsSafe() {
        val sessions = DocumentSessions()
        val first = File(sessions.create(directory.root), "实测.csv").apply { writeText("A") }
        val second = File(sessions.create(directory.root), "实测.csv").apply { writeText("B") }
        val other = directory.newFile("source.gs3d")
        sessions.release(other)
        sessions.release(first)
        sessions.release(first)
        assertTrue(other.exists())
        assertFalse(first.parentFile.exists())
        assertTrue(second.isFile)
        sessions.release(second)
        assertFalse(second.parentFile.exists())
    }
}
