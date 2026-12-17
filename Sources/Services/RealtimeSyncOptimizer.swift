import Foundation
import UIKit
import MatrixSDK

/// Optimization untuk real-time sync dan message handling
class RealtimeSyncOptimizer {
    
    static let shared = RealtimeSyncOptimizer()
    
    private var roomUpdateDebounceTimers: [String: Timer] = [:]
    private var chatListUpdateTimer: Timer?
    
    /// Trigger room update dengan debounce yang lebih aggressive (0.05s instead of 0.10-0.15s)
    func scheduleRoomUpdate(for roomId: String, priority: Bool = false) {
        let delay: TimeInterval = priority ? 0.05 : 0.08
        
        // Cancel existing timer
        roomUpdateDebounceTimers[roomId]?.invalidate()
        
        let timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            NotificationCenter.default.post(name: NSNotification.Name("RoomSummaryDidUpdate_\(roomId)"), object: nil)
            self?.roomUpdateDebounceTimers.removeValue(forKey: roomId)
        }
        roomUpdateDebounceTimers[roomId] = timer
    }
    
    /// Trigger chat list update dengan priority (immediate untuk pesan baru, debounced untuk lain)
    func scheduleChatListUpdate(immediate: Bool = false) {
        chatListUpdateTimer?.invalidate()
        
        let work = {
            NotificationCenter.default.post(name: NSNotification.Name("ChatListDidUpdate"), object: nil)
        }
        
        if immediate {
            DispatchQueue.main.async { work() }
        } else {
            chatListUpdateTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: false) { _ in
                DispatchQueue.main.async { work() }
            }
        }
    }
    
    func cleanup() {
        roomUpdateDebounceTimers.forEach { $0.value.invalidate() }
        roomUpdateDebounceTimers.removeAll()
        chatListUpdateTimer?.invalidate()
        chatListUpdateTimer = nil
    }
}

/// Helper untuk media loading dengan aggressive retry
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
                
                if retryCount < maxRetries && elapsedTime < (timeoutPerAttempt * Double(maxRetries)) {
                    // Exponential backoff dengan jitter
                    let baseDelay = pow(1.5, Double(retryCount - 1)) * 0.2
                    let jitter = Double.random(in: 0..<0.1)
                    let delay = baseDelay + jitter
                    
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                        attemptLoad()
                    }
                } else {
                    // Final fallback
                    DispatchQueue.main.async {
                        if #available(iOS 13.0, *) {
                            let placeholder = UIImage(systemName: "photo.fill")?.withTintColor(.gray, renderingMode: .alwaysOriginal)
                            self.image = placeholder
                        } else {
                            self.backgroundColor = UIColor(white: 0.9, alpha: 1.0)
                            self.image = nil
                        }
                        completion?(nil)
                    }
                }
            }
        }
        
        attemptLoad()
    }
}
