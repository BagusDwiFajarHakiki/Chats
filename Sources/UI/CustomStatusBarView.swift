import UIKit

final class CustomStatusBarView: UIView {
    private let titleLabel = UILabel()
    private let batteryView = CircularBatteryView()
    private let netLabel = UILabel()

    init(title: String = "Chats") {
        super.init(frame: CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: 22))
        setupUI(title: title)
        startMonitoring()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI(title: "Chats")
        startMonitoring()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func setTitle(_ title: String) {
        titleLabel.text = title
    }

    private func setupUI(title: String) {
        backgroundColor = Theme.waHeaderBackground

        titleLabel.text = title
        titleLabel.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        netLabel.text = "WiFi"
        netLabel.font = UIFont.systemFont(ofSize: 10, weight: .medium)
        netLabel.textColor = UIColor(white: 1, alpha: 0.9)
        netLabel.translatesAutoresizingMaskIntoConstraints = false

        batteryView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(titleLabel)
        addSubview(netLabel)
        addSubview(batteryView)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 22),

            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: netLabel.leadingAnchor, constant: -8),

            batteryView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            batteryView.centerYAnchor.constraint(equalTo: centerYAnchor),
            batteryView.widthAnchor.constraint(equalToConstant: 18),
            batteryView.heightAnchor.constraint(equalToConstant: 18),

            netLabel.trailingAnchor.constraint(equalTo: batteryView.leadingAnchor, constant: -6),
            netLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    private func startMonitoring() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        updateBattery()
        NotificationCenter.default.addObserver(self, selector: #selector(updateBattery), name: UIDevice.batteryLevelDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateBattery), name: UIDevice.batteryStateDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateBattery), name: .NSProcessInfoPowerStateDidChange, object: nil)
    }

    @objc private func updateBattery() {
        let level = max(0, UIDevice.current.batteryLevel)
        let state = UIDevice.current.batteryState
        let isCharging = (state == .charging || state == .full)
        let isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        batteryView.configure(level: level < 0 ? 1.0 : level, isCharging: isCharging, isLowPower: isLowPower)
    }
}

private final class CircularBatteryView: UIView {
    private var level: Float = 1.0
    private var isCharging = false
    private var isLowPower = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .clear
    }

    func configure(level: Float, isCharging: Bool, isLowPower: Bool) {
        self.level = min(1.0, max(0.0, level))
        self.isCharging = isCharging
        self.isLowPower = isLowPower
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2 - 1.5
        let lineWidth: CGFloat = 2.0

        // Track ring
        ctx.setStrokeColor(UIColor(white: 1, alpha: 0.25).cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()

        // Progress color
        let ringColor: UIColor
        if isCharging {
            ringColor = UIColor(red: 76/255, green: 217/255, blue: 100/255, alpha: 1)
        } else if isLowPower {
            ringColor = UIColor(red: 255/255, green: 204/255, blue: 0/255, alpha: 1)
        } else if level <= 0.2 {
            ringColor = UIColor(red: 255/255, green: 59/255, blue: 48/255, alpha: 1)
        } else {
            ringColor = .white
        }

        let start = -CGFloat.pi / 2
        let end = start + CGFloat(level) * .pi * 2
        ctx.setStrokeColor(ringColor.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
        ctx.strokePath()

        // Center text: lightning when charging, percent number otherwise
        let label = isCharging ? "⚡" : "\(Int(round(level * 100)))"
        let fontSize: CGFloat = isCharging ? 9 : 6.5
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: fontSize),
            .foregroundColor: ringColor
        ]
        let str = NSAttributedString(string: label, attributes: attrs)
        let size = str.size()
        str.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
    }
}
