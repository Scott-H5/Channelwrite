// main.swift starts the app. Command-line modes run first and exit:
//   --probe <port>                  read the model ID
//   --download <port> <file.d75>    read the memory image into a new file
//   --channels <file.d75>           print the used channels, for checking against CHIRP
//   --table-check <file.d75>        check the channel table without opening a window
//   --menu-check <file.d75>         list the menu's shortcuts and whether each one is enabled
//   --edit-check <file.d75>         check the channel writer, and save a sample edit beside the file
//   --import <image> <csv> <new.d75>  store a CHIRP-layout CSV into a copy of an image, and save it
// With no flags, the app opens its window.
import AppKit

let arguments = CommandLine.arguments
if let flag = arguments.firstIndex(of: "--probe") {
    guard flag + 1 < arguments.count else {
        fputs("Usage: D75Access --probe /dev/cu.usbmodemXXXX\n", stderr)
        exit(2)
    }
    exit(Probe.run(path: arguments[flag + 1]))
}
if let flag = arguments.firstIndex(of: "--download") {
    guard flag + 2 < arguments.count else {
        fputs("Usage: D75Access --download /dev/cu.usbmodemXXXX new-file.d75\n", stderr)
        exit(2)
    }
    exit(Probe.download(path: arguments[flag + 1], to: arguments[flag + 2]))
}

if let flag = arguments.firstIndex(of: "--channels") {
    guard flag + 1 < arguments.count else {
        fputs("Usage: D75Access --channels file.d75\n", stderr)
        exit(2)
    }
    exit(Probe.channels(file: arguments[flag + 1]))
}

if let flag = arguments.firstIndex(of: "--edit-check") {
    guard flag + 1 < arguments.count else {
        fputs("Usage: D75Access --edit-check file.d75\n", stderr)
        exit(2)
    }
    exit(Probe.editCheck(file: arguments[flag + 1]))
}
if let flag = arguments.firstIndex(of: "--import") {
    guard flag + 3 < arguments.count else {
        fputs("Usage: D75Access --import image.d75 channels.csv new-file.d75\n", stderr)
        exit(2)
    }
    exit(Probe.importFile(image: arguments[flag + 1], csv: arguments[flag + 2], output: arguments[flag + 3]))
}
if let flag = arguments.firstIndex(of: "--menu-check") {
    guard flag + 1 < arguments.count else {
        fputs("Usage: D75Access --menu-check file.d75\n", stderr)
        exit(2)
    }
    exit(MainActor.assumeIsolated { Probe.menuCheck(file: arguments[flag + 1]) })
}
if let flag = arguments.firstIndex(of: "--table-check") {
    guard flag + 1 < arguments.count else {
        fputs("Usage: D75Access --table-check file.d75\n", stderr)
        exit(2)
    }
    exit(MainActor.assumeIsolated { Probe.tableCheck(file: arguments[flag + 1]) })
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
