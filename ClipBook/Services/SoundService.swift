import AVFoundation

enum SoundEffect: String, CaseIterable, Identifiable {
  case copy
  case paste
  case delete
  case selectionAdd
  case selectionRemove

  var id: String { rawValue }

  var title: String {
    switch self {
    case .copy: L10n.string("Copy item")
    case .paste: L10n.string("Paste item to active app")
    case .delete: L10n.string("Delete item")
    case .selectionAdd: L10n.string("Add item to selection")
    case .selectionRemove: L10n.string("Remove item from selection")
    }
  }

  var preferenceKeyPath: WritableKeyPath<AppPreferences, Bool> {
    switch self {
    case .copy: \.playSoundOnCopy
    case .paste: \.playSoundOnPaste
    case .delete: \.playSoundOnDelete
    case .selectionAdd: \.playSoundOnSelectionAdd
    case .selectionRemove: \.playSoundOnSelectionRemove
    }
  }

  fileprivate var resource: (name: String, extension: String) {
    switch self {
    case .copy: ("copy", "aiff")
    case .paste: ("paste", "aiff")
    case .delete: ("delete", "aiff")
    case .selectionAdd: ("selection-add", "aiff")
    case .selectionRemove: ("selection-remove", "aiff")
    }
  }
}

nonisolated enum SystemSound {
  static let directory = URL(fileURLWithPath: "/System/Library/Sounds", isDirectory: true)

  static func names(fileManager: FileManager = .default) -> [String] {
    guard let contents = try? fileManager.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: [.isRegularFileKey],
      options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
    ) else {
      return []
    }

    return contents.compactMap { url -> String? in
      guard url.pathExtension.lowercased() == "aiff" else { return nil }
      let baseName = url.deletingPathExtension().lastPathComponent
      guard !baseName.isEmpty,
            Self.url(named: baseName, directory: directory, fileManager: fileManager) != nil else {
        return nil
      }
      return baseName
    }
    .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  }

  /// The sound names a picker offers: the installed sounds, plus the saved
  /// selection when it is no longer installed, so the picker still shows it.
  static func pickerNames(available: [String], selected: String) -> [String] {
    guard !selected.isEmpty, !available.contains(selected) else {
      return available
    }
    return available + [selected]
  }

  static func url(
    named name: String,
    directory: URL = Self.directory,
    fileManager: FileManager = .default
  ) -> URL? {
    guard !name.isEmpty,
          !name.hasPrefix("."),
          !name.contains("/"),
          !name.contains("\\"),
          !name.contains("\0"),
          !name.contains("..") else {
      return nil
    }

    let candidate = directory
      .appendingPathComponent(name, isDirectory: false)
      .appendingPathExtension("aiff")
    let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
    let canonicalDir = directory.resolvingSymlinksInPath().standardizedFileURL

    guard resolved.pathExtension.lowercased() == "aiff",
          resolved.deletingLastPathComponent().path == canonicalDir.path else {
      return nil
    }

    var isDirectory: ObjCBool = false
    guard fileManager.fileExists(atPath: resolved.path, isDirectory: &isDirectory),
          !isDirectory.boolValue,
          (try? resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
      return nil
    }

    return resolved
  }
}

/// What `SoundService` plays through. Tests substitute a recorder so no audio is produced.
nonisolated protocol SoundPlaying: Sendable {
  func play(resource: (name: String, extension: String))
  func play(url: URL)
}

@MainActor
final class SoundService {
  private let player: any SoundPlaying

  init(player: any SoundPlaying = SoundPlayer()) {
    self.player = player
  }

  func play(_ effect: SoundEffect) {
    player.play(resource: effect.resource)
  }

  func playSystemSound(named name: String) {
    guard let url = SystemSound.url(named: name) else {
      return
    }
    player.play(url: url)
  }
}

/// Starting a sound waits on the audio server, which held the main thread for
/// about 15 ms each time, and longer for the first sound of a kind while it was
/// read. A sound played right after deleting an item kept the list from showing
/// the item gone until then, so sounds are read and played on a queue of their
/// own. Only that queue touches the players.
nonisolated final class SoundPlayer: SoundPlaying, @unchecked Sendable {
  private let queue = DispatchQueue(label: "com.ikryanov.clipbook.sound", qos: .userInteractive)
  private var playersByName: [String: AVAudioPlayer] = [:]

  func play(resource: (name: String, extension: String)) {
    queue.async { [self] in
      // Resource folders are flattened into the bundle's Resources directory, so
      // sounds are looked up by name only.
      guard let url = Bundle.main.url(forResource: resource.name, withExtension: resource.extension) else {
        return
      }
      playLoaded(url: url.resolvingSymlinksInPath().standardizedFileURL)
    }
  }

  func play(url: URL) {
    let canonicalURL = url.resolvingSymlinksInPath().standardizedFileURL
    queue.async { [self] in
      playLoaded(url: canonicalURL)
    }
  }

  private func playLoaded(url: URL) {
    let key = url.path
    let player: AVAudioPlayer
    if let existing = playersByName[key] {
      player = existing
    } else if let created = try? AVAudioPlayer(contentsOf: url) {
      created.prepareToPlay()
      playersByName[key] = created
      player = created
    } else {
      return
    }

    // A sound still playing starts over rather than being stopped, which
    // would let go of what it prepared and delay it.
    player.currentTime = 0
    if !player.isPlaying {
      player.play()
    }
  }
}
