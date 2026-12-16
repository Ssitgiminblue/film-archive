import Foundation

struct FrameSummary {
  static func text(frame: Frame, roll: Roll) -> String {
    var fields = [String(format: "%02d", frame.number)]
    if !frame.capturedAt.isEmpty {
      fields.append(frame.capturedAt.replacingOccurrences(of: "T", with: " "))
    }
    if !roll.camera.isEmpty { fields.append(roll.camera) }
    if !frame.lens.isEmpty { fields.append(frame.lens) }
    if !frame.aperture.isEmpty {
      fields.append(
        frame.aperture.lowercased().hasPrefix("f/") ? frame.aperture : "f/" + frame.aperture)
    }
    if !frame.shutter.isEmpty {
      fields.append(frame.shutter + (frame.shutter.hasSuffix("s") ? "" : "s"))
    }
    if !roll.filmDescription.isEmpty { fields.append(roll.filmDescription) }
    if !frame.notes.isEmpty {
      fields.append(
        frame.notes.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(
          of: "\r", with: " "))
    }
    return fields.joined(separator: "  ·  ")
  }
}
