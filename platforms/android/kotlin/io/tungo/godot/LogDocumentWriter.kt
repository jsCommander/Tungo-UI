package io.tungo.godot

import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

/** A successful return means both close and a complete UTF-8 read-back succeeded. */
internal object LogDocumentWriter {
    enum class Stage(val diagnostic: String) {
        OPEN_OUTPUT("journal_export_open_output_failed"),
        WRITE("journal_export_write_failed"),
        CLOSE_OUTPUT("journal_export_close_failed"),
        OPEN_INPUT("journal_export_open_input_failed"),
        VERIFY("journal_export_verify_failed")
    }

    class Failure(val stage: Stage, cause: Exception) : IOException(cause)

    fun write(bytes: ByteArray, openOutput: () -> OutputStream?, openInput: () -> InputStream?) {
        require(bytes.isNotEmpty()) { "Empty journal" }
        var stage = Stage.OPEN_OUTPUT
        try {
            (openOutput() ?: throw IOException("No output stream")).use { output ->
                stage = Stage.WRITE
                output.write(bytes)
                output.flush()
                stage = Stage.CLOSE_OUTPUT
            }
            stage = Stage.OPEN_INPUT
            (openInput() ?: throw IOException("No input stream")).use { input ->
                stage = Stage.VERIFY
                val buffer = ByteArray(8192)
                var offset = 0
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    if (count == 0) throw IOException("Document read returned no data at byte $offset")
                    if (count > bytes.size - offset) throw IOException("Document is longer than ${bytes.size} bytes")
                    for (index in 0 until count) {
                        if (buffer[index] != bytes[offset + index]) {
                            throw IOException("Document contents differ at byte ${offset + index}")
                        }
                    }
                    offset += count
                }
                if (offset != bytes.size) throw IOException("Document ended at byte $offset; expected ${bytes.size} bytes")
            }
        } catch (error: Exception) {
            throw Failure(stage, error)
        }
    }
}
