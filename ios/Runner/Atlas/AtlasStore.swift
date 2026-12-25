import ImageIO
import UIKit

enum Theme: String, Codable, CaseIterable {
  case system = "System"
  case dark = "Dark"
  case light = "Light"

  // The original journal used localized display names as its stored values.
  init(from decoder: Decoder) throws {
    let value = try decoder.singleValueContainer()
    let raw = try value.decode(String.self)
    let previous: [String: Theme] = ["Как на iPhone": .system, "Тёмная": .dark, "Светлая": .light]
    guard let theme = Theme(rawValue: raw) ?? previous[raw] else {
      throw DecodingError.dataCorruptedError(in: value, debugDescription: "Unknown theme")
    }
    self = theme
  }
}

struct Journal: Codable {
  var custom: [Sample] = []
  var bookmarks: Set<String> = []
  var alias = "Explorer"
  var avatar = 10
  var theme = Theme.dark
  var haptics = true
}

@MainActor
final class AtlasStore {
  private(set) var journal = Journal()
  var warning: String?
  private(set) var readOnly = false
  private let folder: URL
  private var database: URL { folder.appendingPathComponent("journal.json") }
  func contains(_ id: String) -> Bool {
    journal.custom.contains { $0.id == id } || Sample.library.contains { $0.id == id }
  }

  init() {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[
      0]
    folder = support.appendingPathComponent("ElementAtlas", isDirectory: true)
    load()
  }

  private func prepare() throws {
    var directory = folder
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try directory.setResourceValues(values)
  }

  func load() {
    do {
      try prepare()
      warning = nil
      if FileManager.default.fileExists(atPath: database.path) {
        journal = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: database))
        if journal.alias == "Исследователь" { journal.alias = "Explorer" }
      }
      readOnly = false
      try clearUnusedPhotos()
    } catch {
      readOnly = true
      warning =
        "Could not open local storage. Editing is paused to protect your data. Try again in Profile."
    }
  }

  private func clearUnusedPhotos() throws {
    let used = Set(journal.custom.compactMap(\.photo))
    for url in try FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: nil)
    where url.pathExtension == "jpg" && !used.contains(url.lastPathComponent) {
      try FileManager.default.removeItem(at: url)
    }
  }

  @discardableResult
  func change(_ update: (inout Journal) -> Void) -> Bool {
    guard !readOnly else {
      warning = "Storage is unavailable. Try again in Profile."
      return false
    }
    var copy = journal
    update(&copy)
    do {
      try JSONEncoder().encode(copy).write(
        to: database, options: [.atomic, .completeFileProtection])
      journal = copy
      return true
    } catch {
      warning = "Could not save changes. Check the free space on your device and try again."
      return false
    }
  }

  func toggle(_ id: String) {
    guard contains(id) else { return }
    change { state in
      if !state.bookmarks.insert(id).inserted { state.bookmarks.remove(id) }
    }
  }

  func save(_ sample: Sample, newPhoto: Data?) -> Bool {
    guard !sample.builtIn, !sample.name.trim.isEmpty, !readOnly else { return false }
    var item = sample
    item.name = sample.name.trim
    item.source = sample.source.trim
    item.symbol = sample.symbol.trim
    if let newPhoto {
      let filename = UUID().uuidString + ".jpg"
      do {
        try newPhoto.write(
          to: folder.appendingPathComponent(filename), options: [.atomic, .completeFileProtection])
        item.photo = filename
      } catch {
        warning = "Could not save the photo. Check the free space on your device."
        return false
      }
    }
    let success = change { state in
      if let index = state.custom.firstIndex(where: { $0.id == item.id }) {
        state.custom[index] = item
      } else {
        state.custom.insert(item, at: 0)
      }
    }
    cleanup()
    return success
  }

  func delete(_ item: Sample) -> Bool {
    guard !item.builtIn else { return false }
    let result = change { state in
      state.custom.removeAll { $0.id == item.id }
      state.bookmarks.remove(item.id)
    }
    cleanup()
    return result
  }

  private func cleanup() {
    do { try clearUnusedPhotos() } catch {
      warning = "Some unused photos could not be removed. The app will try again at next launch."
    }
  }

  func reset() {
    if readOnly {
      do {
        try prepare()
        if FileManager.default.fileExists(atPath: database.path) {
          try FileManager.default.removeItem(at: database)
        }
        readOnly = false
      } catch {
        warning = "Could not clear your data."
        return
      }
    }
    if change({ $0 = Journal() }) {
      cleanup()
    }
  }

  func photo(for id: String, thumbnail: Bool) -> Data? {
    guard let filename = journal.custom.first(where: { $0.id == id })?.photo,
      filename == (filename as NSString).lastPathComponent,
      filename.hasSuffix(".jpg"),
      let data = try? Data(contentsOf: folder.appendingPathComponent(filename))
    else { return nil }
    return thumbnail ? Self.preparePhoto(data, maxSize: 440) : data
  }

  // Decode at bounded resolution, apply orientation, write only pixels to a fresh JPEG.
  nonisolated static func preparePhoto(_ data: Data, maxSize: Int = 1400) -> Data? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxSize,
    ]
    guard let pixels = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    return UIImage(cgImage: pixels).jpegData(compressionQuality: 0.86)
  }
}
