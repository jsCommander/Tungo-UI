package io.tungo.godot

import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

/** A successful return means both close and a complete UTF-8 read-back succeeded. */
internal object LogDocumentWriter {
    fun write(bytes: ByteArray, openOutput: () -> OutputStream?, openInput: () -> InputStream?) {
        require(bytes.isNotEmpty()) { "Empty journal" }
        (openOutput() ?: throw IOException("No output stream")).use { output ->
            output.write(bytes)
            output.flush()
        }
        (openInput() ?: throw IOException("No input stream")).use { input ->
            val buffer = ByteArray(8192)
            var offset = 0
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                if (count == 0 || count > bytes.size - offset) throw IOException("Invalid journal length")
                for (index in 0 until count) {
                    if (buffer[index] != bytes[offset + index]) throw IOException("Journal verification failed")
                }
                offset += count
            }
            if (offset != bytes.size) throw IOException("Incomplete journal")
        }
    }
}
