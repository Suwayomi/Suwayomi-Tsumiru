import Cocoa
import Darwin
import FlutterMacOS

final class TsumiruLocalServerLifecycle {
  static let shared = TsumiruLocalServerLifecycle()

  private let lock = NSLock()
  private var activePid: pid_t = 0

  func register(pid: pid_t) {
    lock.lock()
    activePid = pid
    lock.unlock()
  }

  func clear(pid: pid_t) {
    lock.lock()
    if activePid == pid {
      activePid = 0
    }
    lock.unlock()
  }

  func stopTrackedProcessSync(timeoutSeconds: TimeInterval = 6.0) {
    lock.lock()
    let pid = activePid
    activePid = 0
    lock.unlock()
    guard pid > 0 else { return }
    var status: Int32 = 0
    if waitpid(pid, &status, WNOHANG) == pid { return }
    guard kill(pid, 0) == 0 else { return }
    kill(pid, SIGTERM)
    let deadline = Date().addingTimeInterval(timeoutSeconds)
    while Date() < deadline {
      if waitpid(pid, &status, WNOHANG) == pid { return }
      if kill(pid, 0) != 0 { return }
      usleep(50_000)
    }
    kill(pid, SIGKILL)
    waitpid(pid, &status, 0)
  }
}

enum SandboxContainerMigration {
  private static let sentinelKey = "tsumiru.macosSandboxMigrated"
  private static let supportMarkerName = ".sandbox-migrated"
  private static let ignorableEntries: Set<String> = ["logs", ".DS_Store", ".sandbox-migrated"]
  private static let lock = NSLock()
  private static var attemptedThisLaunch = false

  static func runOnceIfNeeded() {
    lock.lock()
    if attemptedThisLaunch {
      lock.unlock()
      return
    }
    attemptedThisLaunch = true
    lock.unlock()

    let defaults = UserDefaults.standard
    if defaults.bool(forKey: sentinelKey) { return }

    guard let bundleId = Bundle.main.bundleIdentifier, !bundleId.isEmpty else {
      return
    }
    let fm = FileManager.default
    let home = fm.homeDirectoryForCurrentUser
    let containerLib = home
      .appendingPathComponent("Library/Containers")
      .appendingPathComponent(bundleId)
      .appendingPathComponent("Data/Library")
    guard fm.fileExists(atPath: containerLib.path) else {
      defaults.set(true, forKey: sentinelKey)
      defaults.synchronize()
      return
    }

    var prefsOk = true
    let hasExistingPrefs =
      defaults.object(forKey: "flutter.onboardingComplete") != nil ||
      defaults.object(forKey: "flutter.serverUrl") != nil
    if !hasExistingPrefs {
      let oldPlist = containerLib
        .appendingPathComponent("Preferences")
        .appendingPathComponent("\(bundleId).plist")
      if fm.fileExists(atPath: oldPlist.path) {
        if let dict = NSDictionary(contentsOf: oldPlist) as? [String: Any] {
          for (key, value) in dict where key != sentinelKey {
            defaults.set(value, forKey: key)
          }
          defaults.synchronize()
        } else {
          prefsOk = false
        }
      }
    }

    var supportOk = true
    let oldSupport = containerLib
      .appendingPathComponent("Application Support")
      .appendingPathComponent(bundleId)
    if let newSupportRoot = fm.urls(
      for: .applicationSupportDirectory, in: .userDomainMask
    ).first {
      let newSupport = newSupportRoot.appendingPathComponent(bundleId)
      let marker = newSupport.appendingPathComponent(supportMarkerName)
      if fm.fileExists(atPath: oldSupport.path), !fm.fileExists(atPath: marker.path) {
        let existingEntries = (try? fm.contentsOfDirectory(atPath: newSupport.path)) ?? []
        let hasUserData = existingEntries.contains { !ignorableEntries.contains($0) }
        if hasUserData {
          fm.createFile(atPath: marker.path, contents: Data())
        } else {
          let staging = newSupportRoot.appendingPathComponent("\(bundleId).migrating")
          let backup = newSupportRoot.appendingPathComponent("\(bundleId).pre-migration")
          do {
            try fm.createDirectory(
              at: newSupportRoot, withIntermediateDirectories: true)
            if fm.fileExists(atPath: staging.path) {
              try fm.removeItem(at: staging)
            }
            if fm.fileExists(atPath: backup.path) {
              try fm.removeItem(at: backup)
            }
            try fm.copyItem(at: oldSupport, to: staging)
            var movedAside = false
            if fm.fileExists(atPath: newSupport.path) {
              try fm.moveItem(at: newSupport, to: backup)
              movedAside = true
            }
            do {
              try fm.moveItem(at: staging, to: newSupport)
            } catch {
              if movedAside && !fm.fileExists(atPath: newSupport.path) {
                try? fm.moveItem(at: backup, to: newSupport)
              }
              throw error
            }
            fm.createFile(atPath: marker.path, contents: Data())
            if movedAside {
              try? fm.removeItem(at: backup)
            }
          } catch {
            try? fm.removeItem(at: staging)
            supportOk = false
          }
        }
      }
    }

    if prefsOk && supportOk {
      defaults.set(true, forKey: sentinelKey)
      defaults.synchronize()
    }
  }
}

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationWillFinishLaunching(_ notification: Notification) {
    SandboxContainerMigration.runOnceIfNeeded()
    super.applicationWillFinishLaunching(notification)
  }

  override func applicationWillTerminate(_ notification: Notification) {
    TsumiruLocalServerLifecycle.shared.stopTrackedProcessSync()
    super.applicationWillTerminate(notification)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
