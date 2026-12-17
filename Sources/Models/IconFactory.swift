import UIKit

/// Menghasilkan ikon vektor minimalis yang tajam di iOS 12 tanpa SF Symbols (iOS 13+).
enum IconFactory {

    static func gear(size: CGFloat = 22, color: UIColor = .white) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let outerR = rect.width * 0.38
            let innerR = rect.width * 0.16
            let toothLen = rect.width * 0.10

            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(rect.width * 0.085)
            ctx.setLineCap(.round)

            for i in 0..<8 {
                let angle = CGFloat(i) * (.pi / 4.0)
                let p1 = CGPoint(
                    x: center.x + cos(angle) * (outerR - toothLen * 0.4),
                    y: center.y + sin(angle) * (outerR - toothLen * 0.4)
                )
                let p2 = CGPoint(
                    x: center.x + cos(angle) * (outerR + toothLen),
                    y: center.y + sin(angle) * (outerR + toothLen)
                )
                ctx.move(to: p1)
                ctx.addLine(to: p2)
            }
            ctx.strokePath()

            let ringRect = CGRect(
                x: center.x - outerR * 0.72,
                y: center.y - outerR * 0.72,
                width: outerR * 1.44,
                height: outerR * 1.44
            )
            ctx.strokeEllipse(in: ringRect)

            let holeRect = CGRect(
                x: center.x - innerR,
                y: center.y - innerR,
                width: innerR * 2,
                height: innerR * 2
            )
            ctx.strokeEllipse(in: holeRect)
        }
    }

    static func paperclip(size: CGFloat = 20, color: UIColor = Theme.secondaryText) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.65, y: h * 0.28))
            path.addLine(to: CGPoint(x: w * 0.34, y: h * 0.59))
            path.addArc(withCenter: CGPoint(x: w * 0.43, y: h * 0.68), radius: w * 0.13, startAngle: .pi * 0.75, endAngle: .pi * 1.75, clockwise: false)
            path.addLine(to: CGPoint(x: w * 0.74, y: h * 0.37))
            path.addArc(withCenter: CGPoint(x: w * 0.62, y: h * 0.25), radius: w * 0.17, startAngle: -.pi * 0.25, endAngle: .pi * 0.75, clockwise: false)
            path.addLine(to: CGPoint(x: w * 0.26, y: h * 0.61))
            path.addArc(withCenter: CGPoint(x: w * 0.37, y: h * 0.72), radius: w * 0.16, startAngle: .pi * 0.75, endAngle: -.pi * 0.25, clockwise: false)
            path.addLine(to: CGPoint(x: w * 0.69, y: h * 0.40))

            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.085)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addPath(path.cgPath)
            ctx.strokePath()
        }
    }

    static func send(size: CGFloat = 20, color: UIColor = .white) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.16, y: h * 0.20))
            path.addLine(to: CGPoint(x: w * 0.88, y: h * 0.50))
            path.addLine(to: CGPoint(x: w * 0.16, y: h * 0.80))
            path.addLine(to: CGPoint(x: w * 0.30, y: h * 0.54))
            path.addLine(to: CGPoint(x: w * 0.62, y: h * 0.50))
            path.addLine(to: CGPoint(x: w * 0.30, y: h * 0.46))
            path.close()

            ctx.setFillColor(color.cgColor)
            ctx.addPath(path.cgPath)
            ctx.fillPath()
        }
    }

    static func mic(size: CGFloat = 20, color: UIColor = .white) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height

            let capsule = UIBezierPath(
                roundedRect: CGRect(x: w * 0.36, y: h * 0.14, width: w * 0.28, height: h * 0.44),
                cornerRadius: w * 0.14
            )
            ctx.setFillColor(color.cgColor)
            ctx.addPath(capsule.cgPath)
            ctx.fillPath()

            let arc = UIBezierPath(
                arcCenter: CGPoint(x: w * 0.50, y: h * 0.46),
                radius: w * 0.24,
                startAngle: 0,
                endAngle: .pi,
                clockwise: true
            )
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.085)
            ctx.setLineCap(.round)
            ctx.addPath(arc.cgPath)
            ctx.strokePath()

            ctx.move(to: CGPoint(x: w * 0.50, y: h * 0.70))
            ctx.addLine(to: CGPoint(x: w * 0.50, y: h * 0.85))
            ctx.move(to: CGPoint(x: w * 0.34, y: h * 0.85))
            ctx.addLine(to: CGPoint(x: w * 0.66, y: h * 0.85))
            ctx.strokePath()
        }
    }

    static func reply(size: CGFloat = 20, color: UIColor = .white) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.42, y: h * 0.24))
            path.addLine(to: CGPoint(x: w * 0.14, y: h * 0.48))
            path.addLine(to: CGPoint(x: w * 0.42, y: h * 0.72))
            path.move(to: CGPoint(x: w * 0.16, y: h * 0.48))
            path.addQuadCurve(to: CGPoint(x: w * 0.86, y: h * 0.76), controlPoint: CGPoint(x: w * 0.74, y: h * 0.44))

            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.09)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addPath(path.cgPath)
            ctx.strokePath()
        }
    }

    static func forward(size: CGFloat = 20, color: UIColor = .white) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.58, y: h * 0.24))
            path.addLine(to: CGPoint(x: w * 0.86, y: h * 0.48))
            path.addLine(to: CGPoint(x: w * 0.58, y: h * 0.72))
            path.move(to: CGPoint(x: w * 0.84, y: h * 0.48))
            path.addQuadCurve(to: CGPoint(x: w * 0.14, y: h * 0.76), controlPoint: CGPoint(x: w * 0.26, y: h * 0.44))

            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.09)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addPath(path.cgPath)
            ctx.strokePath()
        }
    }

    static func trash(size: CGFloat = 20, color: UIColor = .white) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.085)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            ctx.move(to: CGPoint(x: w * 0.20, y: h * 0.28))
            ctx.addLine(to: CGPoint(x: w * 0.80, y: h * 0.28))
            ctx.move(to: CGPoint(x: w * 0.38, y: h * 0.18))
            ctx.addLine(to: CGPoint(x: w * 0.62, y: h * 0.18))

            let body = UIBezierPath()
            body.move(to: CGPoint(x: w * 0.27, y: h * 0.28))
            body.addLine(to: CGPoint(x: w * 0.32, y: h * 0.82))
            body.addLine(to: CGPoint(x: w * 0.68, y: h * 0.82))
            body.addLine(to: CGPoint(x: w * 0.73, y: h * 0.28))
            ctx.addPath(body.cgPath)

            ctx.move(to: CGPoint(x: w * 0.43, y: h * 0.42))
            ctx.addLine(to: CGPoint(x: w * 0.44, y: h * 0.68))
            ctx.move(to: CGPoint(x: w * 0.57, y: h * 0.42))
            ctx.addLine(to: CGPoint(x: w * 0.56, y: h * 0.68))
            ctx.strokePath()
        }
    }

    static func copyIcon(size: CGFloat = 20, color: UIColor = .white) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.085)
            ctx.setLineJoin(.round)

            let front = UIBezierPath(roundedRect: CGRect(x: w * 0.32, y: h * 0.32, width: w * 0.48, height: h * 0.52), cornerRadius: w * 0.08)
            ctx.addPath(front.cgPath)

            let back = UIBezierPath()
            back.move(to: CGPoint(x: w * 0.64, y: h * 0.28))
            back.addLine(to: CGPoint(x: w * 0.64, y: h * 0.18))
            back.addLine(to: CGPoint(x: w * 0.22, y: h * 0.18))
            back.addLine(to: CGPoint(x: w * 0.22, y: h * 0.66))
            back.addLine(to: CGPoint(x: w * 0.30, y: h * 0.66))
            ctx.addPath(back.cgPath)
            ctx.strokePath()
        }
    }

    static func editPencil(size: CGFloat = 20, color: UIColor = .white) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.09)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.20, y: h * 0.80))
            path.addLine(to: CGPoint(x: w * 0.24, y: h * 0.62))
            path.addLine(to: CGPoint(x: w * 0.68, y: h * 0.18))
            path.addLine(to: CGPoint(x: w * 0.82, y: h * 0.32))
            path.addLine(to: CGPoint(x: w * 0.38, y: h * 0.76))
            path.close()
            ctx.addPath(path.cgPath)
            ctx.strokePath()
        }
    }

    static func archiveBox(size: CGFloat = 20, color: UIColor = Theme.waTealGreen) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.085)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let lid = UIBezierPath(roundedRect: CGRect(x: w * 0.14, y: h * 0.20, width: w * 0.72, height: h * 0.16), cornerRadius: w * 0.04)
            let box = UIBezierPath(roundedRect: CGRect(x: w * 0.20, y: h * 0.36, width: w * 0.60, height: h * 0.44), cornerRadius: w * 0.04)
            ctx.addPath(lid.cgPath)
            ctx.addPath(box.cgPath)

            ctx.move(to: CGPoint(x: w * 0.40, y: h * 0.52))
            ctx.addLine(to: CGPoint(x: w * 0.60, y: h * 0.52))
            ctx.strokePath()
        }
    }

    static func pin(size: CGFloat = 15, color: UIColor = Theme.secondaryText) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setFillColor(color.cgColor)
            ctx.setLineWidth(w * 0.10)
            ctx.setLineCap(.round)

            let head = UIBezierPath()
            head.move(to: CGPoint(x: w * 0.32, y: h * 0.18))
            head.addLine(to: CGPoint(x: w * 0.68, y: h * 0.18))
            head.addLine(to: CGPoint(x: w * 0.62, y: h * 0.46))
            head.addLine(to: CGPoint(x: w * 0.76, y: h * 0.58))
            head.addLine(to: CGPoint(x: w * 0.24, y: h * 0.58))
            head.addLine(to: CGPoint(x: w * 0.38, y: h * 0.46))
            head.close()
            ctx.addPath(head.cgPath)
            ctx.fillPath()

            ctx.move(to: CGPoint(x: w * 0.50, y: h * 0.58))
            ctx.addLine(to: CGPoint(x: w * 0.50, y: h * 0.88))
            ctx.strokePath()
        }
    }

    static func muteBell(size: CGFloat = 15, color: UIColor = Theme.secondaryText) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.095)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let bell = UIBezierPath()
            bell.move(to: CGPoint(x: w * 0.26, y: h * 0.66))
            bell.addLine(to: CGPoint(x: w * 0.30, y: h * 0.38))
            bell.addArc(withCenter: CGPoint(x: w * 0.50, y: h * 0.38), radius: w * 0.20, startAngle: .pi, endAngle: 0, clockwise: true)
            bell.addLine(to: CGPoint(x: w * 0.74, y: h * 0.66))
            bell.close()
            ctx.addPath(bell.cgPath)

            ctx.move(to: CGPoint(x: w * 0.42, y: h * 0.74))
            ctx.addLine(to: CGPoint(x: w * 0.58, y: h * 0.74))

            // Garis silang senyap
            ctx.move(to: CGPoint(x: w * 0.18, y: h * 0.20))
            ctx.addLine(to: CGPoint(x: w * 0.82, y: h * 0.84))
            ctx.strokePath()
        }
    }

    static func eye(visible: Bool, size: CGFloat = 20, color: UIColor = Theme.secondaryText) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setFillColor(color.cgColor)
            ctx.setLineWidth(w * 0.085)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.10, y: h * 0.50))
            path.addQuadCurve(to: CGPoint(x: w * 0.90, y: h * 0.50), controlPoint: CGPoint(x: w * 0.50, y: h * 0.16))
            path.addQuadCurve(to: CGPoint(x: w * 0.10, y: h * 0.50), controlPoint: CGPoint(x: w * 0.50, y: h * 0.84))
            ctx.addPath(path.cgPath)
            ctx.strokePath()

            let pupilR = w * 0.12
            ctx.strokeEllipse(in: CGRect(x: w * 0.50 - pupilR, y: h * 0.50 - pupilR, width: pupilR * 2, height: pupilR * 2))

            if !visible {
                ctx.move(to: CGPoint(x: w * 0.18, y: h * 0.82))
                ctx.addLine(to: CGPoint(x: w * 0.82, y: h * 0.18))
                ctx.strokePath()
            }
        }
    }

    private static func render(size: CGFloat, color: UIColor, draw: (CGContext, CGRect) -> Void) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        let img = renderer.image { context in
            draw(context.cgContext, CGRect(x: 0, y: 0, width: size, height: size))
        }
        return img.withRenderingMode(.alwaysTemplate)
    }
}
