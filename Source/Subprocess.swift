import Foundation

enum Subprocess {
  struct Output {
    let status: Int32
    let text: String
  }

  static func run(executable: String, arguments: [String], combineOutput: Bool = true) throws -> Output {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    let pipe = Pipe()
    if combineOutput { process.standardOutput = pipe }
    process.standardError = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return Output(status: process.terminationStatus, text: String(data: data, encoding: .utf8) ?? "")
  }
}
