package io.tungo.godot

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.OutputStream
import org.junit.Assert.*
import org.junit.Test

class LogDocumentWriterTest {
    private val bytes = "12:00  INFO  [CORE] Подключено\n12:01  WARN  [SERVICE] Повторяем".toByteArray(Charsets.UTF_8)

    @Test fun savesNonEmptyUtf8AndClosesBeforeVerification() {
        var closed = false
        val output = object : ByteArrayOutputStream() {
            override fun close() { closed = true; super.close() }
        }
        LogDocumentWriter.write(bytes, { output }, {
            assertTrue(closed)
            ByteArrayInputStream(output.toByteArray())
        })
        assertArrayEquals(bytes, output.toByteArray())
    }

    @Test fun rejectsEmptyJournalWithoutCreatingDocument() {
        assertThrows(IllegalArgumentException::class.java) {
            LogDocumentWriter.write(byteArrayOf(), { fail("Must not open output"); null }, { null })
        }
    }

    @Test fun rejectsMissingProviderStreams() {
        assertThrows(IOException::class.java) { LogDocumentWriter.write(bytes, { null }, { null }) }
        assertThrows(IOException::class.java) { LogDocumentWriter.write(bytes, { ByteArrayOutputStream() }, { null }) }
    }

    @Test fun rejectsZeroTruncatedChangedAndExtraContent() {
        for (saved in listOf(byteArrayOf(), bytes.copyOf(bytes.size - 1), bytes.copyOf().apply { this[0] = 0 }, bytes + byteArrayOf(0))) {
            assertThrows(IOException::class.java) {
                LogDocumentWriter.write(bytes, { ByteArrayOutputStream() }, { ByteArrayInputStream(saved) })
            }
        }
    }

    @Test fun rejectsWriteFlushAndCloseFailuresWithoutReportingSuccess() {
        for (stage in listOf("write", "flush", "close")) {
            var closed = false
            val output = object : OutputStream() {
                override fun write(value: Int) { if (stage == "write") throw IOException("Full") }
                override fun flush() { if (stage == "flush") throw IOException("Flush failed") }
                override fun close() { closed = true; if (stage == "close") throw IOException("Close failed") }
            }
            assertThrows(IOException::class.java) {
                LogDocumentWriter.write(bytes, { output }, { fail("Must not verify a failed write"); null })
            }
            assertTrue(closed)
        }
    }
}
