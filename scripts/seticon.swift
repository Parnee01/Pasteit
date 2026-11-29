import AppKit

// Gives a file its own icon in Finder (release.sh uses it for Pasteit.dmg).
// Usage: swift scripts/seticon.swift Icon.icns File

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

let arguments = CommandLine.arguments
guard arguments.count == 3 else { fail("usage: swift scripts/seticon.swift Icon.icns File", code: 2) }
guard let icon = NSImage(contentsOfFile: arguments[1]) else { fail("Could not read the icon \(arguments[1]).", code: 1) }
guard NSWorkspace.shared.setIcon(icon, forFile: arguments[2], options: []) else { fail("Could not give \(arguments[2]) its icon.", code: 1) }
