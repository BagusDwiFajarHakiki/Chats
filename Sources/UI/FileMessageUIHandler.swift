import UIKit
import MatrixSDK

/// File message UI handler untuk document preview
class FileMessageUIHandler {
    
    // Store event untuk action handlers
    private static var eventStorage: [Int: MXEvent] = [:]
    private static var viewControllerStorage: [Int: UIViewController] = [:]
    
    static func setupFileUI(
        in cell: MessageBubbleCell,
        for event: MXEvent,
        body: String,
        bubbleView: UIView,
        textRowStack: UIStackView,
        messageLabel: UILabel,
        noticeIconView: UIImageView,
        callbacks: MessageBubbleCellCallbacks?
    ) {
        // Parse file info dari body atau event content
        guard let fileInfo = extractFileInfo(from: event, body: body) else {
            // Fallback ke simple text
            messageLabel.text = "Berkas: \(body)"
            return
        }
        
        // Setup container
        bubbleView.backgroundColor = Theme.cardBackground
        bubbleView.layer.borderWidth = 1
        bubbleView.layer.borderColor = Theme.separatorColor.cgColor
        
        textRowStack.isHidden = false
        textRowStack.axis = .vertical
        textRowStack.spacing = 8
        textRowStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        
        // 1. File icon + filename row
        let headerStack = UIStackView()
        headerStack.axis = .horizontal
        headerStack.spacing = 10
        headerStack.alignment = .top
        
        let fileIconView = UIImageView()
        fileIconView.image = getFileIcon(for: fileInfo.mimeType)
        fileIconView.tintColor = getFileColor(for: fileInfo.mimeType)
        fileIconView.widthAnchor.constraint(equalToConstant: 40).isActive = true
        fileIconView.heightAnchor.constraint(equalToConstant: 40).isActive = true
        fileIconView.contentMode = .center
        
        let infoStack = UIStackView()
        infoStack.axis = .vertical
        infoStack.spacing = 2
        
        let filenameLabel = UILabel()
        filenameLabel.text = fileInfo.filename
        filenameLabel.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
        filenameLabel.textColor = Theme.primaryText
        filenameLabel.numberOfLines = 2
        filenameLabel.lineBreakMode = .byTruncatingMiddle
        
        let metaLabel = UILabel()
        var metaText = ""
        if let fileSize = fileInfo.fileSize {
            metaText += formatFileSize(fileSize)
        }
        if let mimeType = fileInfo.mimeType {
            if !metaText.isEmpty { metaText += " • " }
            metaText += mimeType.uppercased()
        }
        if let pages = fileInfo.pages {
            metaText += " • \(pages) halaman"
        }
        metaLabel.text = metaText.isEmpty ? "Berkas" : metaText
        metaLabel.font = UIFont.systemFont(ofSize: 12)
        metaLabel.textColor = Theme.secondaryText
        
        infoStack.addArrangedSubview(filenameLabel)
        infoStack.addArrangedSubview(metaLabel)
        
        headerStack.addArrangedSubview(fileIconView)
        headerStack.addArrangedSubview(infoStack)
        
        textRowStack.addArrangedSubview(headerStack)
        
        // 2. Action buttons row
        let buttonStack = UIStackView()
        buttonStack.axis = .horizontal
        buttonStack.spacing = 8
        buttonStack.distribution = .fillEqually
        
        // Download button
        let downloadBtn = UIButton(type: .system)
        downloadBtn.setTitle("Unduh", for: .normal)
        downloadBtn.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .medium)
        downloadBtn.setTitleColor(Theme.waHeaderGreen, for: .normal)
        downloadBtn.backgroundColor = Theme.cardBackground
        downloadBtn.layer.cornerRadius = 6
        downloadBtn.layer.borderWidth = 1
        downloadBtn.layer.borderColor = Theme.waHeaderGreen.cgColor
        downloadBtn.heightAnchor.constraint(equalToConstant: 32).isActive = true
        
        let downloadTag = Int(event.eventId.hashValue)
        downloadBtn.tag = downloadTag
        eventStorage[downloadTag] = event
        downloadBtn.addTarget(self, action: #selector(handleDownloadFile(_:)), for: .touchUpInside)
        
        // Open button (jika supported)
        let openBtn = UIButton(type: .system)
        openBtn.setTitle("Buka", for: .normal)
        openBtn.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .medium)
        openBtn.setTitleColor(.white, for: .normal)
        openBtn.backgroundColor = Theme.waHeaderGreen
        openBtn.layer.cornerRadius = 6
        openBtn.heightAnchor.constraint(equalToConstant: 32).isActive = true
        
        let openTag = Int(event.eventId.hashValue) + 1
        openBtn.tag = openTag
        eventStorage[openTag] = event
        viewControllerStorage[openTag] = cell.getViewController()
        openBtn.addTarget(self, action: #selector(handleOpenFile(_:)), for: .touchUpInside)
        
        buttonStack.addArrangedSubview(downloadBtn)
        buttonStack.addArrangedSubview(openBtn)
        
        textRowStack.addArrangedSubview(buttonStack)
        
        messageLabel.isHidden = true
        noticeIconView.isHidden = true
    }
    
    // MARK: - Button Actions
    
    @objc private static func handleDownloadFile(_ sender: UIButton) {
        guard let event = eventStorage[sender.tag] else { return }
        
        MatrixService.shared.downloadFileForSharing(for: event) { url in
            guard let url = url else {
                print("File download failed")
                return
            }
            
            // Show success message
            DispatchQueue.main.async {
                let alert = UIAlertController(title: "Berkas Tersimpan", message: "File tersimpan di Documents", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                // Present dari window
                UIApplication.shared.windows.first?.rootViewController?.present(alert, animated: true)
            }
        }
    }
    
    @objc private static func handleOpenFile(_ sender: UIButton) {
        guard let event = eventStorage[sender.tag],
              let viewController = viewControllerStorage[sender.tag] else { return }
        
        MatrixService.shared.downloadFileForSharing(for: event) { url in
            guard let url = url else { return }
            
            let mimeType = (event.content?["info"] as? [String: Any])?["mimetype"] as? String
            DispatchQueue.main.async {
                FileOpenHandler.openFile(url: url, mimeType: mimeType, viewController: viewController)
            }
        }
    }
    
    // MARK: - Helpers
    
    private static func extractFileInfo(from event: MXEvent, body: String) -> FileInfo? {
        guard let content = event.content as? [String: Any] else { return nil }
        
        let filename = body.isEmpty ? (content["filename"] as? String ?? "Berkas") : body
        let infoDict = content["info"] as? [String: Any]
        let fileSize = (infoDict?["size"] as? NSNumber)?.int64Value
        let mimeType = (infoDict?["mimetype"] as? String) ?? "application/octet-stream"
        let url = content["url"] as? String
        
        // Extract pages untuk PDF
        var pages: Int? = nil
        if mimeType.contains("pdf"), let customContent = content["custom"] as? [String: Any],
           let pgCount = customContent["page_count"] as? Int {
            pages = pgCount
        }
        
        guard !filename.isEmpty && url != nil else { return nil }
        
        return FileInfo(
            filename: filename,
            fileSize: fileSize,
            mimeType: extractMimeTypeExtension(mimeType),
            url: url,
            pages: pages
        )
    }
    
    private static func extractMimeTypeExtension(_ mimeType: String) -> String? {
        let ext = mimeType.split(separator: "/").last.map(String.init)
        return ext?.isEmpty == false ? ext : nil
    }
    
    private static func getFileIcon(for mimeType: String?) -> UIImage? {
        guard let mimeType = mimeType?.lowercased() else { return UIImage(named: "file.icon") }
        
        switch mimeType {
        case _ where mimeType.contains("pdf"):
            return createFileIcon(text: "PDF", color: UIColor(red: 220/255, green: 20/255, blue: 60/255, alpha: 1))
        case _ where mimeType.contains("word"), mimeType.contains("document"):
            return createFileIcon(text: "DOC", color: UIColor(red: 0/255, green: 102/255, blue: 204/255, alpha: 1))
        case _ where mimeType.contains("excel"), mimeType.contains("spreadsheet"):
            return createFileIcon(text: "XLS", color: UIColor(red: 0/255, green: 176/255, blue: 80/255, alpha: 1))
        case _ where mimeType.contains("powerpoint"), mimeType.contains("presentation"):
            return createFileIcon(text: "PPT", color: UIColor(red: 255/255, green: 102/255, blue: 0/255, alpha: 1))
        case _ where mimeType.contains("audio"):
            return createFileIcon(text: "MP3", color: Theme.waAccentGreen)
        case _ where mimeType.contains("video"):
            return createFileIcon(text: "MP4", color: Theme.waReadBlue)
        case _ where mimeType.contains("zip"), mimeType.contains("compressed"):
            return createFileIcon(text: "ZIP", color: UIColor(red: 255/255, green: 165/255, blue: 0/255, alpha: 1))
        default:
            return createFileIcon(text: "FILE", color: Theme.secondaryText)
        }
    }
    
    private static func createFileIcon(text: String, color: UIColor) -> UIImage? {
        let rect = CGRect(x: 0, y: 0, width: 40, height: 40)
        UIGraphicsBeginImageContextWithOptions(rect.size, false, 0)
        defer { UIGraphicsEndImageContext() }
        
        // Draw background
        color.setFill()
        UIBezierPath(roundedRect: CGRect(x: 2, y: 2, width: 36, height: 36), cornerRadius: 4).fill()
        
        // Draw text
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: 10),
            .foregroundColor: UIColor.white
        ]
        let attributedString = NSAttributedString(string: text, attributes: attrs)
        let textRect = CGRect(x: 0, y: 14, width: 40, height: 12)
        attributedString.draw(in: textRect.offsetBy(dx: 0, dy: -2))
        
        return UIGraphicsGetImageFromCurrentImageContext()
    }
    
    private static func getFileColor(for mimeType: String?) -> UIColor {
        guard let mimeType = mimeType?.lowercased() else { return Theme.secondaryText }
        
        switch mimeType {
        case _ where mimeType.contains("pdf"):
            return UIColor(red: 220/255, green: 20/255, blue: 60/255, alpha: 1)
        case _ where mimeType.contains("word"):
            return UIColor(red: 0/255, green: 102/255, blue: 204/255, alpha: 1)
        case _ where mimeType.contains("excel"):
            return UIColor(red: 0/255, green: 176/255, blue: 80/255, alpha: 1)
        case _ where mimeType.contains("powerpoint"):
            return UIColor(red: 255/255, green: 102/255, blue: 0/255, alpha: 1)
        default:
            return Theme.secondaryText
        }
    }
    
    private static func formatFileSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
    
    struct FileInfo {
        let filename: String
        let fileSize: Int64?
        let mimeType: String?
        let url: String?
        let pages: Int?
    }
}

