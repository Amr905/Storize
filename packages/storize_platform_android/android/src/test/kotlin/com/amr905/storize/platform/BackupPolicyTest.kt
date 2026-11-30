package com.amr905.storize.platform

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream

class BackupPolicyTest {
    @Test
    fun `keeps a normal name`() {
        assertEquals("storize-backup-20261130.json", BackupPolicy.sanitizeName("storize-backup-20261130.json"))
    }

    @Test
    fun `strips path parts and odd characters`() {
        assertEquals("evil.json", BackupPolicy.sanitizeName("../../data/evil.json"))
        assertEquals("ab_b.json", BackupPolicy.sanitizeName("a b?_*b"))
        assertEquals("x.json", BackupPolicy.sanitizeName("C:\\temp\\x.json"))
    }

    @Test
    fun `adds the json extension once and falls back for empty names`() {
        assertEquals("backup.json", BackupPolicy.sanitizeName("backup"))
        assertEquals("storize-backup.json", BackupPolicy.sanitizeName(null))
        assertEquals("storize-backup.json", BackupPolicy.sanitizeName("..."))
    }

    @Test
    fun `limits the name length`() {
        assertTrue(BackupPolicy.sanitizeName("a".repeat(500)).length <= 64)
    }

    @Test
    fun `size cap accepts the limit and refuses one byte more`() {
        BackupPolicy.requireWithinCap(BackupPolicy.MAX_BYTES.toLong())
        val e = assertThrows(PluginException::class.java) { BackupPolicy.requireWithinCap(BackupPolicy.MAX_BYTES + 1L) }
        assertEquals(ErrorCodes.INVALID_ARGUMENT, e.code)
    }

    @Test
    fun `capped read returns small input and refuses oversize input`() {
        assertEquals(3, BackupPolicy.readCapped(ByteArrayInputStream(ByteArray(3))).size)
        assertThrows(PluginException::class.java) {
            BackupPolicy.readCapped(ByteArrayInputStream(ByteArray(BackupPolicy.MAX_BYTES + 1)))
        }
    }
}
