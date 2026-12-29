// main.swift starts the app. Command-line modes run first and exit:
//   --probe <port>                  read the model ID
//   --download <port> <file.d75>    read the memory image into a new file
//   --channels <file.d75>           print the used channels, for checking against CHIRP
//   --table-check <file.d75>        check the channel table without opening a window
//   --trash-check <file>            move one throwaway file to the Trash, the way Delete does
//   --backup-check <file.d75>       check the backup list, copy and import in a scratch folder
//   --menu-check <file.d75>         list the menu's shortcuts and whether each one is enabled
//   --priority <port> <MHz> --yes  WRITES to the radio: sets the priority channel and leaves it set
//   --scan-edges <port> <lower MHz> <upper MHz> --yes  WRITES to the radio: sets Lower00 and Upper00, leaves them set
//   --special-test <port> --yes  WRITES to the radio: changes WX1 and VHF Call (A), reads back, restores
//   --digital-test <port> --memory N --yes  WRITES to the radio: makes one analog memory DV, reads back, restores it
//   --write-test <port> --yes [--memories N | --pick 1,7]  WRITES to the radio: renames memories, then restores them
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
// Writes to the radio. Runs only when --yes is given too, so it cannot start by accident.
if let flag = arguments.firstIndex(of: "--editor-check") {
    guard flag + 1 < arguments.count else {
        fputs("Usage: D75Access --editor-check file.d75\n", stderr)
        exit(2)
    }
    exit(MainActor.assumeIsolated { Probe.editorFieldCheck(file: arguments[flag + 1]) })
}
if let flag = arguments.firstIndex(of: "--scan-edges") {
    // Usage: --scan-edges <port> <lower MHz> <upper MHz> --yes. Sets Lower00 and Upper00 and leaves them set.
    guard flag + 2 < arguments.count, arguments.contains("--yes"),
          let lower = Double(arguments[flag + 2]), let upper = Double(arguments[flag + 3]) else {
        fputs("Usage: D75Access --scan-edges /dev/cu.usbmodemXXXX <lower MHz> <upper MHz> --yes\n", stderr)
        exit(2)
    }
    exit(MainActor.assumeIsolated {
        Probe.scanEdgesWrite(path: arguments[flag + 1], lowerHz: UInt32((lower * 1_000_000).rounded()),
                             upperHz: UInt32((upper * 1_000_000).rounded()))
    })
}
if let flag = arguments.firstIndex(of: "--priority") {
    // Usage: --priority <port> <MHz> --yes. Sets the priority channel and leaves it set.
    guard flag + 2 < arguments.count, arguments.contains("--yes"), let mhz = Double(arguments[flag + 2]) else {
        fputs("Usage: D75Access --priority /dev/cu.usbmodemXXXX <MHz> --yes\n", stderr)
        exit(2)
    }
    exit(MainActor.assumeIsolated { Probe.priorityWrite(path: arguments[flag + 1], hz: UInt32((mhz * 1_000_000).rounded())) })
}
if let flag = arguments.firstIndex(of: "--special-test") {
    // Changes WX1's name and VHF Call (A)'s name and frequency, writes, reads back, and restores them.
    guard flag + 1 < arguments.count, arguments.contains("--yes") else {
        fputs("Usage: D75Access --special-test /dev/cu.usbmodemXXXX --yes\n", stderr)
        exit(2)
    }
    exit(MainActor.assumeIsolated { Probe.specialTest(path: arguments[flag + 1]) })
}
if let flag = arguments.firstIndex(of: "--digital-test") {
    // Changes one analog memory to DV with test call signs, writes, reads back, and restores it.
    guard flag + 1 < arguments.count, arguments.contains("--yes") else {
        fputs("Usage: D75Access --digital-test /dev/cu.usbmodemXXXX --memory N --yes\n", stderr)
        exit(2)
    }
    var memory = 1
    if let n = arguments.firstIndex(of: "--memory"), n + 1 < arguments.count, let value = Int(arguments[n + 1]) {
        memory = value
    }
    exit(MainActor.assumeIsolated { Probe.digitalTest(path: arguments[flag + 1], memory: memory) })
}
if let flag = arguments.firstIndex(of: "--write-test") {
    guard flag + 1 < arguments.count, arguments.contains("--yes") else {
        fputs("Usage: D75Access --write-test /dev/cu.usbmodemXXXX --yes\n", stderr)
        exit(2)
    }
    // --memories N tests the first N analog memories; --pick 1,7 tests the memories named.
    var count = 1
    var pick: [Int]? = nil
    if let n = arguments.firstIndex(of: "--memories"), n + 1 < arguments.count, let value = Int(arguments[n + 1]), value >= 1 {
        count = value
    }
    if let n = arguments.firstIndex(of: "--pick"), n + 1 < arguments.count {
        pick = arguments[n + 1].split(separator: ",").compactMap { Int($0) }
    }
    exit(Probe.writeTest(path: arguments[flag + 1], count: count, pick: pick))
}
if let flag = arguments.firstIndex(of: "--restore-test") {
    guard flag + 2 < arguments.count, arguments.contains("--yes") else {
        fputs("Usage: D75Access --restore-test /dev/cu.usbmodemXXXX backup.d75 --yes\n", stderr)
        exit(2)
    }
    exit(WriteTest.restoreFromBackup(path: arguments[flag + 1], backupPath: arguments[flag + 2]))
}
if let flag = arguments.firstIndex(of: "--menu-check") {
    guard flag + 1 < arguments.count else {
        fputs("Usage: D75Access --menu-check file.d75\n", stderr)
        exit(2)
    }
    exit(MainActor.assumeIsolated { Probe.menuCheck(file: arguments[flag + 1]) })
}
if let flag = arguments.firstIndex(of: "--backup-check") {
    guard flag + 1 < arguments.count else {
        fputs("Usage: D75Access --backup-check file.d75\n", stderr)
        exit(2)
    }
    exit(Probe.backupCheck(file: arguments[flag + 1]))
}
if let flag = arguments.firstIndex(of: "--trash-check") {
    guard flag + 1 < arguments.count else {
        fputs("Usage: D75Access --trash-check file\n", stderr)
        exit(2)
    }
    exit(MainActor.assumeIsolated { Probe.trashCheck(path: arguments[flag + 1]) })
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
