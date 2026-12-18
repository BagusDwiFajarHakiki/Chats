import UIKit
import MatrixSDK

/// Optimasi realtime sync dan media loading untuk chat
class RealtimeSyncOptimizer {
    static let shared = RealtimeSyncOptimizer()
    
    private let imageLoadQueue = DispatchQueue(label: "com.chats.imageload", attributes: .concurrent)
}

extension UIImageView {
    func loadMediaWithRetry(from event: MXEvent, maxRetries: Int = 4, timeoutPerAttempt: TimeInterval = 6.0, completion: ((UIImage?) -> Void)? = nil) {
        var retryCount = 0
        let startTime = Date()
        
        func attemptLoad() {
            MatrixService.shared.loadImage(for: event) { [weak self] img in
                guard let self = self else { return }
                
                if let img = img {
                    // Sukses — set image dengan fade animation
                    DispatchQueue.main.async {
                        UIView.transition(with: self, duration: 0.15, options: .transitionCrossDissolve, animations: {
                            self.image = img
                            self.backgroundColor = .clear
                        }, completion: nil)
                        completion?(img)
                    }
                    return
                }
                
                retryCount += 1
                let elapsedTime = Date().timeIntervalSince(startTime)
                
                if retryCount >= maxRetries || elapsedTime > (TimeInterval(maxRetries) * timeoutPerAttempt) {
                    // Final fallback: show placeholder
                    DispatchQueue.main.async {
                        self.backgroundColor = UIColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1.0)
                        self.image = self.createPlaceholderImage()
                        self.contentMode = .center
                        completion?(nil)
                    }
                    return
                }
                
                // Exponential backoff retry
                let delay = TimeInterval(pow(2.0, Double(retryCount - 1)))
                DispatchQueue.main.asyncAfter(deadline: .now() + min(delay, timeoutPerAttempt)) {
                    attemptLoad()
                }
            }
        }
        
        attemptLoad()
    }
    
    private func createPlaceholderImage() -> UIImage? {
        let rect = CGRect(x: 0, y: 0, width: 40, height: 40)
        UIGraphicsBeginImageContextWithOptions(rect.size, false, 0)
        defer { UIGraphicsEndImageContext() }
        
        // Draw photo icon using bezier paths (iOS 12 compatible)
        let gray = UIColor.lightGray
        gray.setStroke()
        
        // Frame
        UIBezierPath(rect: CGRect(x: 2, y: 4, width: 36, height: 28)).stroke()
        
        // Circle (sun icon di kanan atas)
        UIBezierPath(arcCenter: CGPoint(x: 28, y: 10), radius: 3, startAngle: 0, endAngle: .pi * 2, clockwise: true).stroke()
        
        // Mountain lines
        let mountain = UIBezierPath()
        mountain.move(to: CGPoint(x: 2, y: 24))
        mountain.addLine(to: CGPoint(x: 12, y: 12))
        mountain.addLine(to: CGPoint(x: 22, y: 20))
        mountain.addLine(to: CGPoint(x: 38, y: 6))
        mountain.stroke()
        
        return UIGraphicsGetImageFromCurrentImageContext()
    }
}
