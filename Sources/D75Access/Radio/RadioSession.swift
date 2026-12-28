// RadioSession.swift talks to the radio in its text command language
// (the same "ID" and "0M PROGRAM" commands CHIRP uses).
//
// This file only reads. It sends the wake-up bytes and the ID query, and never
// writes memory. Upload code belongs in a separate file, added later after
// the read-only steps are tested on a real radio.

import Foundation

struct RadioIdentity: Equatable {
    let model: String  // for example "TH-D75"
    let baud: Int      // the speed at which the radio answered
}

enum RadioSessionError: Error, CustomStringConvertible {
    case noResponse
    case unexpectedReply(String)
    case unsupportedModel(String)

    var description: String {
        switch self {
        case .noResponse:
            return "The radio did not answer. Check the cable, that the radio is on, and that no other program has the port open."
        case .unexpectedReply(let reply):
            return "The radio sent an unexpected reply: \(reply)"
        case .unsupportedModel(let model):
            return "This app supports the TH-D75. The radio reported \(model)."
        }
    }
}

enum RadioSession {
    /// Speeds to try, in CHIRP's order.
    static let detectionBauds = [9600, 19200, 38400, 57600]

    /// Sends one command and returns the reply without its trailing carriage return.
    /// Commands end with a carriage return, as in CHIRP's `command()` method.
    static func command(_ text: String, on port: SerialPort, timeout: TimeInterval = 1) throws -> String {
        try port.writeBytes(Array((text + "\r").utf8))
        let reply = port.readUntil(0x0D, timeout: timeout)
        return String(decoding: reply, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Opens the port, retrying for up to 10 seconds. Right after the radio leaves programming mode,
    /// its USB connection re-enumerates, and configuring the port then fails with "Device not configured".
    /// Nothing is sent by a failed open, so retrying is safe for reads and writes alike.
    static func openWithRetry(path: String) throws -> SerialPort {
        // Give the radio time to finish leaving programming mode and resetting its USB link.
        // Opening straight away, as the first attempts did, failed or got no reply.
        Thread.sleep(forTimeInterval: 2)
        var attempts = 0
        while true {
            let port = SerialPort(path: path)
            do {
                try port.open(baud: detectionBauds[0])
                Thread.sleep(forTimeInterval: 0.5)  // let the link settle before the first command
                return port
            } catch {
                port.close()
                attempts += 1
                if attempts >= 20 { throw error }
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
    }

    /// Finds the speed the radio answers at, then reads its model ID.
    /// Mirrors CHIRP's `_detect_baud` and `get_id`.
    static func identify(on port: SerialPort) throws -> RadioIdentity {
        for baud in detectionBauds {
            try port.setBaud(baud)
            // Two carriage returns wake the radio's serial interface.
            try port.writeBytes([0x0D, 0x0D])
            _ = port.readBytes(count: 32, timeout: 0.25)

            // Like CHIRP's _detect_baud, a bad reply at one speed just means
            // "try the next speed", not an error. Only a model mismatch stops us.
            guard let reply = try? command("ID", on: port), reply.hasPrefix("ID ") else {
                continue
            }
            let model = String(reply.dropFirst(3))
            // CHIRP accepts a reply that is a prefix of its own model name ("TH-D75").
            guard "TH-D75".hasPrefix(model) else {
                throw RadioSessionError.unsupportedModel(model)
            }
            return RadioIdentity(model: model, baud: baud)
        }
        throw RadioSessionError.noResponse
    }
}
