import UIKit

/// Menghasilkan ikon vektor minimalis yang tajam di iOS 12 tanpa SF Symbols (iOS 13+).
enum IconFactory {

    static func gear(size: CGFloat = 22, color: UIColor = .white) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let outerR = rect.width * 0.43
            let baseR = rect.width * 0.32
            let innerR = rect.width * 0.145
            let teeth = 6

            let path = UIBezierPath()
            let step = (CGFloat.pi * 2) / CGFloat(teeth)
            let toothHalf = step * 0.16
            let valleyHalf = step * 0.24

            for i in 0..<teeth {
                let mid = CGFloat(i) * step - (.pi / 2)
                let a1 = mid - valleyHalf
                let a2 = mid - toothHalf
                let a3 = mid + toothHalf
                let a4 = mid + valleyHalf

                let p1 = CGPoint(x: center.x + cos(a1) * baseR, y: center.y + sin(a1) * baseR)
                let p2 = CGPoint(x: center.x + cos(a2) * outerR, y: center.y + sin(a2) * outerR)
                let p3 = CGPoint(x: center.x + cos(a3) * outerR, y: center.y + sin(a3) * outerR)
                let p4 = CGPoint(x: center.x + cos(a4) * baseR, y: center.y + sin(a4) * baseR)

                if i == 0 {
                    path.move(to: p1)
                } else {
                    path.addLine(to: p1)
                }
                path.addLine(to: p2)
                path.addLine(to: p3)
                path.addLine(to: p4)
            }
            path.close()

            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(rect.width * 0.08)
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.addPath(path.cgPath)
            ctx.strokePath()

            let holeRect = CGRect(
                x: center.x - innerR,
                y: center.y - innerR,
                width: innerR * 2,
                height: innerR * 2
            )
            ctx.strokeEllipse(in: holeRect)
        }
    }

    static func plus(size: CGFloat = 20, color: UIColor = Theme.secondaryText) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.105)
            ctx.setLineCap(.round)

            ctx.move(to: CGPoint(x: w * 0.50, y: h * 0.18))
            ctx.addLine(to: CGPoint(x: w * 0.50, y: h * 0.82))
            ctx.move(to: CGPoint(x: w * 0.18, y: h * 0.50))
            ctx.addLine(to: CGPoint(x: w * 0.82, y: h * 0.50))
            ctx.strokePath()
        }
    }

    static func search(size: CGFloat = 20, color: UIColor = .white) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.105)
            ctx.setLineCap(.round)

            let circleRect = CGRect(x: w * 0.14, y: h * 0.14, width: w * 0.50, height: h * 0.50)
            ctx.strokeEllipse(in: circleRect)

            ctx.move(to: CGPoint(x: w * 0.58, y: h * 0.58))
            ctx.addLine(to: CGPoint(x: w * 0.86, y: h * 0.86))
            ctx.strokePath()
        }
    }

    static func arrowDown(size: CGFloat = 18, color: UIColor = Theme.secondaryText) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.115)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.22, y: h * 0.36))
            path.addLine(to: CGPoint(x: w * 0.50, y: h * 0.66))
            path.addLine(to: CGPoint(x: w * 0.78, y: h * 0.36))
            ctx.addPath(path.cgPath)
            ctx.strokePath()
        }
    }

    static func backChevron(size: CGFloat = 20, color: UIColor = .white) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.125)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.66, y: h * 0.18))
            path.addLine(to: CGPoint(x: w * 0.32, y: h * 0.50))
            path.addLine(to: CGPoint(x: w * 0.66, y: h * 0.82))
            ctx.addPath(path.cgPath)
            ctx.strokePath()
        }
    }

    static func singleCheck(size: CGFloat = 14, color: UIColor = Theme.secondaryText) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.115)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.18, y: h * 0.54))
            path.addLine(to: CGPoint(x: w * 0.40, y: h * 0.76))
            path.addLine(to: CGPoint(x: w * 0.84, y: h * 0.26))
            ctx.addPath(path.cgPath)
            ctx.strokePath()
        }
    }

    static func doubleCheck(width: CGFloat = 18, height: CGFloat = 13, color: UIColor = Theme.secondaryText) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height))
        let img = renderer.image { context in
            let ctx = context.cgContext
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(1.55)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            // Centang kiri (pertama)
            let p1 = UIBezierPath()
            p1.move(to: CGPoint(x: width * 0.08, y: height * 0.55))
            p1.addLine(to: CGPoint(x: width * 0.28, y: height * 0.78))
            p1.addLine(to: CGPoint(x: width * 0.62, y: height * 0.22))
            ctx.addPath(p1.cgPath)

            // Centang kanan (kedua, bergeser sejajar rapi seperti WhatsApp)
            let p2 = UIBezierPath()
            p2.move(to: CGPoint(x: width * 0.43, y: height * 0.65))
            p2.addLine(to: CGPoint(x: width * 0.56, y: height * 0.78))
            p2.addLine(to: CGPoint(x: width * 0.92, y: height * 0.22))
            ctx.addPath(p2.cgPath)

            ctx.strokePath()
        }
        return img.withRenderingMode(.alwaysTemplate)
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

    static func close(size: CGFloat = 18, color: UIColor = .white) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.12)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: w * 0.22, y: h * 0.22))
            ctx.addLine(to: CGPoint(x: w * 0.78, y: h * 0.78))
            ctx.move(to: CGPoint(x: w * 0.78, y: h * 0.22))
            ctx.addLine(to: CGPoint(x: w * 0.22, y: h * 0.78))
            ctx.strokePath()
        }
    }

    static func play(size: CGFloat = 16, color: UIColor = Theme.waTealGreen) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.26, y: h * 0.18))
            path.addLine(to: CGPoint(x: w * 0.82, y: h * 0.50))
            path.addLine(to: CGPoint(x: w * 0.26, y: h * 0.82))
            path.close()
            ctx.setFillColor(color.cgColor)
            ctx.addPath(path.cgPath)
            ctx.fillPath()
        }
    }

    static func pause(size: CGFloat = 16, color: UIColor = Theme.waTealGreen) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setFillColor(color.cgColor)
            ctx.fill(CGRect(x: w * 0.24, y: h * 0.20, width: w * 0.18, height: h * 0.60))
            ctx.fill(CGRect(x: w * 0.58, y: h * 0.20, width: w * 0.18, height: h * 0.60))
        }
    }

    static func camera(size: CGFloat = 16, color: UIColor = Theme.secondaryText) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.09)
            ctx.setLineJoin(.round)

            let body = UIBezierPath(roundedRect: CGRect(x: w * 0.12, y: h * 0.28, width: w * 0.76, height: h * 0.52), cornerRadius: w * 0.10)
            ctx.addPath(body.cgPath)

            let top = UIBezierPath()
            top.move(to: CGPoint(x: w * 0.34, y: h * 0.28))
            top.addLine(to: CGPoint(x: w * 0.40, y: h * 0.18))
            top.addLine(to: CGPoint(x: w * 0.60, y: h * 0.18))
            top.addLine(to: CGPoint(x: w * 0.66, y: h * 0.28))
            ctx.addPath(top.cgPath)
            ctx.strokePath()

            let r = w * 0.14
            ctx.strokeEllipse(in: CGRect(x: w * 0.50 - r, y: h * 0.54 - r, width: r * 2, height: r * 2))
        }
    }

    static func video(size: CGFloat = 16, color: UIColor = Theme.waTealGreen) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.09)
            ctx.setLineJoin(.round)

            let body = UIBezierPath(roundedRect: CGRect(x: w * 0.12, y: h * 0.26, width: w * 0.54, height: h * 0.48), cornerRadius: w * 0.10)
            ctx.addPath(body.cgPath)

            let lens = UIBezierPath()
            lens.move(to: CGPoint(x: w * 0.66, y: h * 0.42))
            lens.addLine(to: CGPoint(x: w * 0.88, y: h * 0.28))
            lens.addLine(to: CGPoint(x: w * 0.88, y: h * 0.72))
            lens.addLine(to: CGPoint(x: w * 0.66, y: h * 0.58))
            lens.close()
            ctx.addPath(lens.cgPath)
            ctx.strokePath()
        }
    }

    static func stickerIcon(size: CGFloat = 16, color: UIColor = Theme.secondaryText) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.09)
            ctx.setLineJoin(.round)

            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.20, y: h * 0.16))
            path.addLine(to: CGPoint(x: w * 0.80, y: h * 0.16))
            path.addLine(to: CGPoint(x: w * 0.80, y: h * 0.60))
            path.addLine(to: CGPoint(x: w * 0.56, y: h * 0.84))
            path.addLine(to: CGPoint(x: w * 0.20, y: h * 0.84))
            path.close()
            ctx.addPath(path.cgPath)

            ctx.move(to: CGPoint(x: w * 0.56, y: h * 0.84))
            ctx.addLine(to: CGPoint(x: w * 0.56, y: h * 0.60))
            ctx.addLine(to: CGPoint(x: w * 0.80, y: h * 0.60))
            ctx.strokePath()
        }
    }

    static func lock(size: CGFloat = 15, color: UIColor = Theme.secondaryText) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.095)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let shackle = UIBezierPath(arcCenter: CGPoint(x: w * 0.50, y: h * 0.38), radius: w * 0.18, startAngle: .pi, endAngle: 0, clockwise: true)
            ctx.addPath(shackle.cgPath)
            ctx.move(to: CGPoint(x: w * 0.32, y: h * 0.38))
            ctx.addLine(to: CGPoint(x: w * 0.32, y: h * 0.46))
            ctx.move(to: CGPoint(x: w * 0.68, y: h * 0.38))
            ctx.addLine(to: CGPoint(x: w * 0.68, y: h * 0.46))

            let body = UIBezierPath(roundedRect: CGRect(x: w * 0.22, y: h * 0.46, width: w * 0.56, height: h * 0.38), cornerRadius: w * 0.08)
            ctx.addPath(body.cgPath)
            ctx.strokePath()
        }
    }

    static func warning(size: CGFloat = 15, color: UIColor = .systemRed) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setFillColor(color.cgColor)
            ctx.setLineWidth(w * 0.095)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let tri = UIBezierPath()
            tri.move(to: CGPoint(x: w * 0.50, y: h * 0.16))
            tri.addLine(to: CGPoint(x: w * 0.86, y: h * 0.82))
            tri.addLine(to: CGPoint(x: w * 0.14, y: h * 0.82))
            tri.close()
            ctx.addPath(tri.cgPath)
            ctx.move(to: CGPoint(x: w * 0.50, y: h * 0.40))
            ctx.addLine(to: CGPoint(x: w * 0.50, y: h * 0.60))
            ctx.strokePath()

            let dotR = w * 0.055
            ctx.fillEllipse(in: CGRect(x: w * 0.50 - dotR, y: h * 0.70 - dotR, width: dotR * 2, height: dotR * 2))
        }
    }

    static func checkCircle(size: CGFloat = 44, color: UIColor = Theme.waAccentGreen) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.08)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            ctx.strokeEllipse(in: rect.insetBy(dx: w * 0.10, dy: h * 0.10))
            let check = UIBezierPath()
            check.move(to: CGPoint(x: w * 0.30, y: h * 0.52))
            check.addLine(to: CGPoint(x: w * 0.44, y: h * 0.66))
            check.addLine(to: CGPoint(x: w * 0.70, y: h * 0.36))
            ctx.addPath(check.cgPath)
            ctx.strokePath()
        }
    }

    static func crossCircle(size: CGFloat = 44, color: UIColor = UIColor(red: 229/255, green: 57/255, blue: 53/255, alpha: 1)) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.08)
            ctx.setLineCap(.round)

            ctx.strokeEllipse(in: rect.insetBy(dx: w * 0.10, dy: h * 0.10))
            ctx.move(to: CGPoint(x: w * 0.34, y: h * 0.34))
            ctx.addLine(to: CGPoint(x: w * 0.66, y: h * 0.66))
            ctx.move(to: CGPoint(x: w * 0.66, y: h * 0.34))
            ctx.addLine(to: CGPoint(x: w * 0.34, y: h * 0.66))
            ctx.strokePath()
        }
    }

    static func clock(size: CGFloat = 15, color: UIColor = Theme.secondaryText) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.095)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            ctx.strokeEllipse(in: rect.insetBy(dx: w * 0.14, dy: h * 0.14))
            ctx.move(to: CGPoint(x: w * 0.50, y: h * 0.30))
            ctx.addLine(to: CGPoint(x: w * 0.50, y: h * 0.52))
            ctx.addLine(to: CGPoint(x: w * 0.66, y: h * 0.62))
            ctx.strokePath()
        }
    }

    static func document(size: CGFloat = 18, color: UIColor = Theme.secondaryText) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setFillColor(color.cgColor)
            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.2, y: h * 0.1))
            path.addLine(to: CGPoint(x: w * 0.62, y: h * 0.1))
            path.addLine(to: CGPoint(x: w * 0.82, y: h * 0.3))
            path.addLine(to: CGPoint(x: w * 0.82, y: h * 0.9))
            path.addLine(to: CGPoint(x: w * 0.2, y: h * 0.9))
            path.close()
            path.fill()
        }
    }

    static func phone(size: CGFloat = 16, color: UIColor = Theme.secondaryText) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.16)
            ctx.setLineCap(.round)
            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.26, y: h * 0.28))
            path.addQuadCurve(to: CGPoint(x: w * 0.72, y: h * 0.74), controlPoint: CGPoint(x: w * 0.32, y: h * 0.68))
            path.stroke()
        }
    }

    static func smiley(size: CGFloat = 18, color: UIColor = Theme.primaryText) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            let center = CGPoint(x: w / 2, y: h / 2)
            let radius = min(w, h) * 0.42
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w * 0.09)
            ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()

            ctx.setFillColor(color.cgColor)
            let eyeR = w * 0.075
            ctx.addArc(center: CGPoint(x: w * 0.36, y: h * 0.40), radius: eyeR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.fillPath()
            ctx.addArc(center: CGPoint(x: w * 0.64, y: h * 0.40), radius: eyeR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.fillPath()

            let mouth = UIBezierPath()
            mouth.move(to: CGPoint(x: w * 0.29, y: h * 0.56))
            mouth.addLine(to: CGPoint(x: w * 0.71, y: h * 0.56))
            mouth.addArc(withCenter: CGPoint(x: w * 0.50, y: h * 0.56), radius: w * 0.21, startAngle: 0, endAngle: .pi, clockwise: true)
            mouth.close()
            mouth.fill()
        }
    }

    static func shift(filled: Bool, size: CGFloat = 13, color: UIColor = Theme.primaryText) -> UIImage {
        return render(size: size, color: color) { ctx, rect in
            let w = rect.width
            let h = rect.height
            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.50, y: h * 0.14))
            path.addLine(to: CGPoint(x: w * 0.86, y: h * 0.54))
            path.addLine(to: CGPoint(x: w * 0.65, y: h * 0.54))
            path.addLine(to: CGPoint(x: w * 0.65, y: h * 0.84))
            path.addLine(to: CGPoint(x: w * 0.35, y: h * 0.84))
            path.addLine(to: CGPoint(x: w * 0.35, y: h * 0.54))
            path.addLine(to: CGPoint(x: w * 0.14, y: h * 0.54))
            path.close()
            if filled {
                ctx.setFillColor(color.cgColor)
                path.fill()
            } else {
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(w * 0.11)
                ctx.setLineJoin(.round)
                path.stroke()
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
