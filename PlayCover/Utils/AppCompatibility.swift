//
//  AppCompatibility.swift
//  PlayCover
//

import Foundation
import injection

enum AppCompatibility {
    private static let clapperBundleIdentifier = "com.newsclapper.video"
    private static let libraryName = "ClapperCompatibility.dylib"
    private static let libraryLoadPath = "@executable_path/Frameworks/ClapperCompatibility.dylib"

    /// Installs the app-specific shim before the enclosing application is signed.
    /// Returns whether the caller needs to renew the application's signature.
    @discardableResult
    static func installIfNeeded(info: AppInfo, executable: URL) async throws -> Bool {
        guard info.bundleIdentifier == clapperBundleIdentifier else { return false }
        guard let resources = Bundle.main.resourceURL else {
            throw "PlayCover compatibility resources are unavailable."
        }

        let source = resources.appendingPathComponent("Compatibility").appendingPathComponent(libraryName)
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: source.path) else {
            throw "Clapper compatibility library is missing. Rebuild PlayCover before installing this app."
        }

        let frameworks = executable.deletingLastPathComponent().appendingPathComponent("Frameworks")
        let target = frameworks.appendingPathComponent(libraryName)
        var changed = false
        let coverSource = resources.appendingPathComponent("Compatibility/WMS-Cover.png")
        let coverTarget = executable.deletingLastPathComponent().appendingPathComponent("WMS-Cover.png")
        guard fileManager.fileExists(atPath: coverSource.path) else {
            throw "Clapper privacy cover is missing. Rebuild PlayCover before installing this app."
        }
        if !fileManager.contentsEqual(atPath: coverSource.path, andPath: coverTarget.path) {
            try Data(contentsOf: coverSource).write(to: coverTarget, options: .atomic)
            changed = true
        }
        if !fileManager.contentsEqual(atPath: source.path, andPath: target.path) {
            try fileManager.createDirectory(at: frameworks, withIntermediateDirectories: true)
            let library = try Data(contentsOf: source)
            try library.write(to: target, options: .atomic)
            try target.setBinaryPosixPermissions(0o755)
            try Shell.signMacho(target)
            changed = true
        } else if (try? Shell.run(print: false, "/usr/bin/codesign", "--verify", "--strict", target.path)) == nil {
            try Shell.signMacho(target)
            changed = true
        }

        if try !isLibraryLoaded(in: executable) {
            let injected: Bool = await withCheckedContinuation { continuation in
                Inject.injectMachO(machoPath: executable.path,
                                   cmdType: .loadDylib,
                                   backup: false,
                                   injectPath: libraryLoadPath,
                                   finishHandle: { continuation.resume(returning: $0) })
            }
            guard injected, try isLibraryLoaded(in: executable) else {
                throw "Could not add the Clapper compatibility library to the app executable."
            }
            changed = true
        }

        if info[bool: "UIRequiresFullScreen"] != false {
            info[bool: "UIRequiresFullScreen"] = false
            try info.write()
            changed = true
        }

        return changed
    }

    private static func isLibraryLoaded(in executable: URL) throws -> Bool {
        var binary = try Data(contentsOf: executable)
        try Macho.stripBinary(&binary)
        var found = false
        _ = try Macho.iterateLoadCommands(binary: binary) { offset, shouldSwap in
            let command = binary.extract(load_command.self, offset: offset,
                                         swap: shouldSwap ? swap_load_command:nil)
            guard command.cmd == UInt32(LC_LOAD_DYLIB) else { return false }
            let library = binary.extract(dylib_command.self, offset: offset,
                                         swap: shouldSwap ? swap_dylib_command:nil)
            let path = String(data: binary, offset: offset, commandSize: Int(library.cmdsize),
                              loadCommandString: library.dylib.name)
            found = path == libraryLoadPath
            return found
        }
        return found
    }
}
