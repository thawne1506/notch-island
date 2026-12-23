//
//  MediaRemoteAdapterProcesses.swift
//  DynamicIsland
//
//  The Now Playing adapter runs as a separate `perl` process. Quitting the
//  app never reaches the controllers' deinit, and a crash skips everything,
//  so without this the adapter outlives the app and keeps polling
//  MediaRemote. Every launched adapter is recorded here and stopped on quit;
//  ones left behind by an earlier crash are stopped at the next launch.
//

import Foundation

enum MediaRemoteAdapterProcesses {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var running: [Process] = []

    /// The adapter script's name, as it appears in a process's command line.
    static let scriptName = "mediaremote-adapter.pl"

    /// Records a launched adapter so quitting stops it.
    static func register(_ process: Process) {
        lock.lock()
        running.removeAll { !$0.isRunning }
        running.append(process)
        lock.unlock()
    }

    /// Stops every adapter this app launched. Called on quit.
    static func terminateAll() {
        lock.lock()
        let processes = running
        running.removeAll()
        lock.unlock()
        for process in processes where process.isRunning {
            process.terminate()
        }
    }

    /// Stops adapters left behind by an earlier run of this same app: ones
    /// whose parent died (adopted by launchd, pid 1) and whose script lives in
    /// this app's bundle. Another copy of the app that is still running keeps
    /// its own adapters, which still have it as parent.
    static func cleanUpOrphans() {
        guard let scriptPath = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl")?.path else { return }
        DispatchQueue.global(qos: .utility).async {
            let ps = Process()
            ps.executableURL = URL(fileURLWithPath: "/bin/ps")
            ps.arguments = ["-axo", "pid=,ppid=,command="]
            let output = Pipe()
            ps.standardOutput = output
            ps.standardError = FileHandle.nullDevice
            guard (try? ps.run()) != nil else { return }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            ps.waitUntilExit()
            guard let listing = String(data: data, encoding: .utf8) else { return }
            for pid in orphanedAdapterPIDs(in: listing, scriptPath: scriptPath) {
                kill(pid, SIGTERM)
            }
        }
    }

    /// The pids in a `ps -axo pid=,ppid=,command=` listing that are orphaned
    /// adapters running `scriptPath`.
    static func orphanedAdapterPIDs(in listing: String, scriptPath: String) -> [pid_t] {
        listing.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard fields.count == 3,
                  let pid = pid_t(fields[0]), let parent = pid_t(fields[1]),
                  parent == 1,
                  fields[2].contains(scriptPath) else { return nil }
            return pid
        }
    }
}
