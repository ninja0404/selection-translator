import Foundation
import CryptoKit

final class Download: NSObject, URLSessionDownloadDelegate {
    private let report: @Sendable (Double) -> Void

    init(report: @escaping @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let step = Int64(Weights.bytes / 200)
        if totalBytesWritten / step > (totalBytesWritten - bytesWritten) / step {
            report(min(1, Double(totalBytesWritten) / Double(Weights.bytes)))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}

    func install() async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (temp, response) = try await session.download(from: Weights.source, delegate: self)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize == Weights.bytes else {
            throw TranslationError("下载不完整，请重新下载")
        }
        report(1)
        var hash = SHA256()
        let file = try FileHandle(forReadingFrom: temp)
        defer { try? file.close() }
        while let chunk = try file.read(upToCount: 4_194_304), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == Weights.sha256 else {
            throw TranslationError("模型校验未通过，已取消安装")
        }
        try Task.checkCancellation()
        let manager = FileManager.default
        try manager.createDirectory(at: Weights.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if manager.fileExists(atPath: Weights.file.path) {
            _ = try manager.replaceItemAt(Weights.file, withItemAt: temp)
        } else {
            try manager.moveItem(at: temp, to: Weights.file)
        }
    }
}
