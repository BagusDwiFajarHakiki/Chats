import Foundation
import UIKit
import MatrixSDK

/// Helper untuk file download dan open
extension MatrixService {
    
    /// Download file ke Documents folder untuk share/open
    func downloadFileForSharing(for event: MXEvent, completion: @escaping (URL?) -> Void) {
        loadMediaFile(for: event) { [weak self] tempURL in
            guard let tempURL = tempURL else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            
            // Copy ke Documents
            let documentsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let fileName = (event.content?["body"] as? String) ?? "File"
            let targetURL = documentsDir.appendingPathComponent(fileName)
            
            do {
                // Remove jika sudah exist
                if FileManager.default.fileExists(atPath: targetURL.path) {
                    try FileManager.default.removeItem(at: targetURL)
                }
                try FileManager.default.copyItem(at: tempURL, to: targetURL)
                DispatchQueue.main.async { completion(targetURL) }
            } catch {
                DispatchQueue.main.async { completion(nil) }
            }
        }
    }
    
    /// Check apakah file type bisa dibuka di app
    static func canOpenFileInApp(_ mimeType: String) -> Bool {
        let supported = [
            "application/pdf",
            "text/plain",
            "text/html",
            "image/jpeg",
            "image/png",
            "image/gif",
            "image/webp",
            "application/vnd.ms-word.document",
            "application/vnd.ms-excel",
            "application/vnd.ms-powerpoint",
            "application/msword",
            "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
            "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            "application/vnd.openxmlformats-officedocument.presentationml.presentation"
        ]
        return supported.contains(where: { mimeType.lowercased().contains($0) })
    }
    
    /// Get extension untuk file type
    static func getFileExtension(for mimeType: String) -> String? {
        let mimeToExt: [String: String] = [
            "application/pdf": "pdf",
            "text/plain": "txt",
            "text/html": "html",
            "image/jpeg": "jpg",
            "image/png": "png",
            "image/gif": "gif",
            "image/webp": "webp",
            "application/msword": "doc",
            "application/vnd.openxmlformats-officedocument.wordprocessingml.document": "docx",
            "application/vnd.ms-excel": "xls",
            "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": "xlsx",
            "application/vnd.ms-powerpoint": "ppt",
            "application/vnd.openxmlformats-officedocument.presentationml.presentation": "pptx",
            "audio/mpeg": "mp3",
            "audio/mp4": "m4a",
            "video/mp4": "mp4",
            "application/zip": "zip",
            "application/x-rar-compressed": "rar"
        ]
        return mimeToExt[mimeType.lowercased()]
    }
}

/// Helper untuk open file di app atau share
class FileOpenHandler {
    
    static func openFile(url: URL, mimeType: String?, viewController: UIViewController) {
        if let mimeType = mimeType, MatrixService.canOpenFileInApp(mimeType) {
            // Try open in app
            openInApp(url: url, viewController: viewController)
        } else {
            // Share via system
            shareFile(url: url, viewController: viewController)
        }
    }
    
    private static func openInApp(url: URL, viewController: UIViewController) {
        // Check jika bisa open dengan QLPreviewController (iOS 12+)
        if #available(iOS 10.0, *) {
            let previewController = QLPreviewController()
            previewController.dataSource = FilePreviewDataSource(fileURL: url)
            previewController.delegate = FilePreviewDelegate()
            viewController.navigationController?.pushViewController(previewController, animated: true)
        }
    }
    
    private static func shareFile(url: URL, viewController: UIViewController) {
        let activityVC = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        
        // iPad support
        if let popover = activityVC.popoverPresentationController {
            popover.sourceView = viewController.view
            popover.sourceRect = CGRect(x: viewController.view.bounds.midX, y: viewController.view.bounds.midY, width: 0, height: 0)
        }
        
        viewController.present(activityVC, animated: true)
    }
}

// MARK: - QLPreviewController support

import QuickLook

class FilePreviewDataSource: NSObject, QLPreviewControllerDataSource {
    let fileURL: URL
    
    init(fileURL: URL) {
        self.fileURL = fileURL
    }
    
    func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
        return 1
    }
    
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        return fileURL as QLPreviewItem
    }
}

class FilePreviewDelegate: NSObject, QLPreviewControllerDelegate {
    // Optional delegate methods jika dibutuhkan
}
