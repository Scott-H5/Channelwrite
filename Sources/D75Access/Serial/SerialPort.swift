// SerialPort.swift wraps one macOS serial device (for example /dev/cu.usbmodem…).
//
// Why POSIX calls and not Foundation streams? The radio needs exact control
// over line settings, read timeouts, and the DTR/RTS and hardware-flow lines.
// CHIRP sets these the same way (chirp/chirp_common.py and chirp/wxui/clone.py),
// so we match it here.
//
// Why "cu." and not "tty."? On macOS the "cu." device opens without waiting for
// a carrier signal, so a missing or sleeping radio fails fast instead of hanging.

import Darwin
import Foundation

enum SerialError: Error, CustomStringConvertible {
    case openFailed(path: String, code: Int32)
    case configFailed(code: Int32)
    case writeFailed(code: Int32)

    var description: String {
        switch self {
        case .openFailed(let path, let code):
            return "Could not open \(path): \(String(cString: strerror(code)))"
        case .configFailed(let code):
            return "Could not configure the serial port: \(String(cString: strerror(code)))"
        case .writeFailed(let code):
            return "Could not write to the radio: \(String(cString: strerror(code)))"
        }
    }
}

final class SerialPort {
    let path: String
    private var fd: Int32 = -1

    init(path: String) {
        self.path = path
    }

    deinit {
        close()
    }

    var isOpen: Bool { fd >= 0 }

    /// Opens the device at 8N1 with hardware flow control and asserts DTR and RTS.
    /// The settings mirror CHIRP's defaults. The Mac-only hardware-flow setting
    /// comes from CHIRP's TH-D74/D75 driver (HARDWARE_FLOW on darwin).
    func open(baud: Int) throws {
        // O_NOCTTY stops the radio from becoming our controlling terminal.
        // O_NONBLOCK stops open() from waiting; we clear it once the port is open.
        let descriptor = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard descriptor >= 0 else {
            throw SerialError.openFailed(path: path, code: errno)
        }
        fd = descriptor

        // Back to blocking mode. Reads use their own deadline (see readBytes).
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK)

        var settings = termios()
        guard tcgetattr(fd, &settings) == 0 else {
            throw SerialError.configFailed(code: errno)
        }
        // Raw mode: no echo, no line editing, no special characters.
        cfmakeraw(&settings)
        settings.c_cflag |= tcflag_t(CS8 | CREAD | CLOCAL)
        settings.c_cflag &= ~tcflag_t(PARENB | CSTOPB)
        settings.c_cflag |= tcflag_t(CRTSCTS)  // hardware flow control, as CHIRP does on macOS

        // VMIN 0 and VTIME 1 make each read return after at most 0.1 s.
        // readBytes() enforces the longer overall deadline itself.
        withUnsafeMutableBytes(of: &settings.c_cc) { cc in
            cc[Int(VMIN)] = 0
            cc[Int(VTIME)] = 1
        }
        guard tcsetattr(fd, TCSANOW, &settings) == 0 else {
            throw SerialError.configFailed(code: errno)
        }

        try setBaud(baud)
        assertLines()
    }

    func close() {
        guard fd >= 0 else { return }
        Darwin.close(fd)
        fd = -1
    }

    /// Changes speed without reopening the port. The radio's detection step
    /// tries several speeds in turn.
    func setBaud(_ baud: Int) throws {
        var settings = termios()
        guard tcgetattr(fd, &settings) == 0 else {
            throw SerialError.configFailed(code: errno)
        }
        // macOS accepts plain numeric speeds through cfsetspeed.
        guard cfsetspeed(&settings, speed_t(baud)) == 0 else {
            throw SerialError.configFailed(code: errno)
        }
        guard tcsetattr(fd, TCSANOW, &settings) == 0 else {
            throw SerialError.configFailed(code: errno)
        }
        tcflush(fd, TCIOFLUSH)  // drop bytes left over from the previous speed
    }

    /// Sends bytes and waits until the OS has sent them.
    func writeBytes(_ bytes: [UInt8]) throws {
        guard !bytes.isEmpty else { return }
        var sent = 0
        try bytes.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            while sent < bytes.count {
                let n = Darwin.write(fd, base + sent, bytes.count - sent)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw SerialError.writeFailed(code: errno)
                }
                sent += n
            }
        }
        tcdrain(fd)
    }

    /// Reads up to `count` bytes, or fewer if the deadline passes first.
    /// Returning fewer bytes is normal for a quiet radio, so callers check the length.
    func readBytes(count: Int, timeout: TimeInterval) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(count)
        let deadline = Date().addingTimeInterval(timeout)
        var byte: UInt8 = 0
        while result.count < count && Date() < deadline {
            let n = Darwin.read(fd, &byte, 1)
            if n == 1 {
                result.append(byte)
            } else if n < 0 && errno != EINTR {
                break  // a real error: return what we have
            }
        }
        return result
    }

    /// Reads until the terminator byte, or until the deadline. The terminator is included.
    func readUntil(_ terminator: UInt8, timeout: TimeInterval) -> [UInt8] {
        var result: [UInt8] = []
        let deadline = Date().addingTimeInterval(timeout)
        var byte: UInt8 = 0
        while Date() < deadline {
            let n = Darwin.read(fd, &byte, 1)
            if n == 1 {
                result.append(byte)
                if byte == terminator { break }
            } else if n < 0 && errno != EINTR {
                break
            }
        }
        return result
    }

    /// Asserts DTR and RTS, which CHIRP does by default (WANTS_DTR, WANTS_RTS).
    private func assertLines() {
        var bits = Int32(TIOCM_DTR | TIOCM_RTS)
        _ = ioctl(fd, UInt(TIOCMBIS), &bits)
    }
}
