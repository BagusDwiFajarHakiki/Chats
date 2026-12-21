import UIKit

final class CustomStatusBarView: UIView {
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .extraLight))
    private let titleLabel = UILabel()
    private let timeLabel = UILabel()
    private let wifiView = WifiIconView()
    private let batteryView = CircularBatteryView()
    private var clockTimer: Timer?

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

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
        clockTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    func setTitle(_ title: String) {
        titleLabel.text = title
    }

    func applyTheme() {
        backgroundColor = .clear
        blurView.effect = UIBlurEffect(style: Theme.isDark ? .dark : .extraLight)
        let fg: UIColor = Theme.isDark ? .white : Theme.primaryText
        titleLabel.textColor = fg
        timeLabel.textColor = fg
        wifiView.setColor(fg)
        batteryView.setBaseColor(fg)
        updateBattery()
    }

    private func setupUI(title: String) {
        backgroundColor = .clear
        isUserInteractionEnabled = false

        titleLabel.text = title
        titleLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        timeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        timeLabel.textAlignment = .center
        timeLabel.translatesAutoresizingMaskIntoConstraints = false

        wifiView.translatesAutoresizingMaskIntoConstraints = false
        batteryView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(blurView)
        addSubview(titleLabel)
        addSubview(timeLabel)
        addSubview(wifiView)
        addSubview(batteryView)

        blurView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 22),

            blurView.topAnchor.constraint(equalTo: topAnchor),
            blurView.bottomAnchor.constraint(equalTo: bottomAnchor),
            blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: trailingAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: timeLabel.leadingAnchor, constant: -8),

            timeLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            timeLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            batteryView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            batteryView.centerYAnchor.constraint(equalTo: centerYAnchor),
            batteryView.widthAnchor.constraint(equalToConstant: 16),
            batteryView.heightAnchor.constraint(equalToConstant: 16),

            wifiView.trailingAnchor.constraint(equalTo: batteryView.leadingAnchor, constant: -6),
            wifiView.centerYAnchor.constraint(equalTo: centerYAnchor),
            wifiView.widthAnchor.constraint(equalToConstant: 14),
            wifiView.heightAnchor.constraint(equalToConstant: 14)
        ])

        applyTheme()
        updateClock()
    }

    private func startMonitoring() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        updateBattery()
        updateClock()
        NotificationCenter.default.addObserver(self, selector: #selector(updateBattery), name: UIDevice.batteryLevelDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateBattery), name: UIDevice.batteryStateDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateBattery), name: .NSProcessInfoPowerStateDidChange, object: nil)
        clockTimer = Timer.scheduledTimer(timeInterval: 30, target: self, selector: #selector(updateClock), userInfo: nil, repeats: true)
    }

    @objc private func updateClock() {
        timeLabel.text = CustomStatusBarView.clockFormatter.string(from: Date())
    }

    @objc private func updateBattery() {
        let rawLevel = UIDevice.current.batteryLevel
        let level = rawLevel < 0 ? Float(1.0) : max(0, rawLevel)
        let state = UIDevice.current.batteryState
        let isCharging = (state == .charging || state == .full)
        let isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        batteryView.configure(level: level, isCharging: isCharging, isLowPower: isLowPower)
    }
}

private final class WifiIconView: UIView {
    private var iconColor: UIColor = .white

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .clear
    }

    func setColor(_ color: UIColor) {
        iconColor = color
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        // Solid iPod/iOS filled Wi-Fi fan wedge
        let origin = CGPoint(x: rect.midX, y: rect.maxY - 2)
        let radius = rect.height - 4
        ctx.setFillColor(iconColor.cgColor)
        ctx.move(to: origin)
        ctx.addArc(center: origin, radius: radius, startAngle: -.pi * 0.74, endAngle: -.pi * 0.26, clockwise: false)
        ctx.closePath()
        ctx.fillPath()
    }
}

private final class CircularBatteryView: UIView {
    private var level: Float = 1.0
    private var isCharging = false
    private var isLowPower = false
    private var baseColor: UIColor = .white

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .clear
    }

    func setBaseColor(_ color: UIColor) {
        baseColor = color
        setNeedsDisplay()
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
        let radius = min(rect.width, rect.height) / 2 - 1.4
        let lineWidth: CGFloat = 2.3

        ctx.setStrokeColor(baseColor.withAlphaComponent(0.28).cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()

        let ringColor: UIColor
        if isCharging {
            ringColor = UIColor(red: 52/255, green: 199/255, blue: 89/255, alpha: 1)
        } else if isLowPower {
            ringColor = UIColor(red: 245/255, green: 184/255, blue: 0/255, alpha: 1)
        } else if level <= 0.2 {
            ringColor = UIColor(red: 255/255, green: 59/255, blue: 48/255, alpha: 1)
        } else {
            ringColor = baseColor
        }

        // Drain clockwise starting from 12 o'clock
        let start = -CGFloat.pi / 2 + CGFloat(1.0 - level) * .pi * 2
        let end = -CGFloat.pi / 2 + .pi * 2
        ctx.setStrokeColor(ringColor.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
        ctx.strokePath()

        if isCharging {
            // Crisp iOS-style vector lightning bolt
            let w = rect.width
            let h = rect.height
            let bolt = UIBezierPath()
            bolt.move(to: CGPoint(x: w * 0.56, y: h * 0.20))
            bolt.addLine(to: CGPoint(x: w * 0.34, y: h * 0.53))
            bolt.addLine(to: CGPoint(x: w * 0.51, y: h * 0.53))
            bolt.addLine(to: CGPoint(x: w * 0.44, y: h * 0.80))
            bolt.addLine(to: CGPoint(x: w * 0.66, y: h * 0.47))
            bolt.addLine(to: CGPoint(x: w * 0.49, y: h * 0.47))
            bolt.close()
            ctx.setFillColor(ringColor.cgColor)
            bolt.fill()
        } else {
            let pctVal = Int(round(level * 100))
            if pctVal < 100 {
                let pct = "\(pctVal)"
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.boldSystemFont(ofSize: 5.2),
                    .foregroundColor: ringColor
                ]
                let str = NSAttributedString(string: pct, attributes: attrs)
                let size = str.size()
                str.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
            }
        }
    }
}
