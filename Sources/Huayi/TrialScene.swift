import SwiftUI

struct TrialScene: View {
    let example: Example
    @Environment(\.colorScheme) private var scheme

    private var night: Bool { scheme == .dark }
    private var paper: Color {
        switch example {
        case .harbor: night ? Color(red: 0.10, green: 0.18, blue: 0.22) : Color(red: 0.91, green: 0.97, blue: 0.98)
        case .server: night ? Color(red: 0.13, green: 0.15, blue: 0.26) : Color(red: 0.93, green: 0.95, blue: 1)
        case .japanese: night ? Color(red: 0.22, green: 0.15, blue: 0.22) : Color(red: 1, green: 0.94, blue: 0.94)
        }
    }

    var body: some View {
        paper.overlay(alignment: .trailing) {
            Canvas { context, _ in
                let water = example == .harbor
                let city = example == .server
                let ink = Color(red: 0.07, green: 0.20, blue: 0.32)
                let haze = water ? Color.cyan : (city ? .indigo : .pink)
                let sea = water ? Color(red: 0.08, green: 0.56, blue: 0.61) : .indigo
                let glow = night ? Color(red: 0.94, green: 0.92, blue: 0.79) : Color(red: 1, green: 0.73, blue: 0.43)
                func fill(_ points: [(CGFloat, CGFloat)], _ color: Color) {
                    var path = Path()
                    path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
                    path.closeSubpath()
                    context.fill(path, with: .color(color))
                }
                func line(_ x: CGFloat, _ y: CGFloat, _ length: CGFloat, _ color: Color, _ height: CGFloat = 1) {
                    let box = CGRect(x: x, y: y, width: length, height: height)
                    context.fill(Path(roundedRect: box, cornerRadius: height / 2), with: .color(color))
                }
                func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: Color) {
                    let box = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: box), with: .color(color))
                }
                func wash(_ y: CGFloat, _ bottom: CGFloat, _ colors: [Color]) {
                    let rect = CGRect(x: 0, y: y, width: 260, height: bottom - y)
                    context.fill(Path(rect), with: .linearGradient(Gradient(colors: colors),
                        startPoint: CGPoint(x: 0, y: y), endPoint: CGPoint(x: 0, y: bottom)))
                }

                wash(0, 126, [haze.opacity(night ? 0.29 : 0.44), paper, glow.opacity(0.44)])
                let sunX: CGFloat = city ? 219 : (water ? 146 : 199)
                let sunY: CGFloat = city ? 39 : 58
                let radius: CGFloat = city ? 12 : (water ? 23 : 27)
                let sun = example == .japanese && !night ? Color(red: 1, green: 0.47, blue: 0.43) : glow
                circle(sunX, sunY, radius + 9, sun.opacity(0.14))
                circle(sunX, sunY, radius, sun)
                for (x, y, width) in [(92, 63, 44), (110, 67, 53), (196, 45, 52), (220, 41, 36), (166, 81, 70)] {
                    line(CGFloat(x), CGFloat(y), CGFloat(width), .white.opacity(night ? 0.2 : 0.55), 1.6)
                }

                if city {
                    for layer in 0..<2 {
                        for i in 0..<16 {
                            let x = CGFloat(i * 14 + layer * 6 + 52)
                            let y = CGFloat(62 + (i * 71 + layer * 17) % 40 + layer * 20)
                            let tone = layer == 0 ? sea.opacity(0.28) : ink.opacity(0.7)
                            fill([(x,y), (x+13,y), (x+13,127), (x,127)], tone)
                            for n in 0..<4 {
                                line(x + 3, y + 4 + CGFloat(n * 5), 6, glow.opacity(0.75))
                            }
                        }
                    }
                    for (x, y) in [(116, 64), (174, 36), (223, 73), (255, 50)] {
                        let pt = CGPoint(x: x, y: y)
                        var link = Path()
                        link.move(to: CGPoint(x: 168, y: 97))
                        link.addQuadCurve(to: pt, control: CGPoint(x: pt.x, y: pt.y - 24))
                        context.stroke(link, with: .color(.white.opacity(0.86)), lineWidth: 1.2)
                        circle(pt.x, pt.y, 7, .white.opacity(0.3))
                        circle(pt.x, pt.y, 3.2, .white)
                    }
                    circle(168, 97, 5, .white)
                } else {
                    if example == .japanese {
                        fill([(30,122),(97,87),(141,49),(156,49),(189,82),(260,118),(260,128),(30,128)], sea.opacity(0.54))
                        fill([(109,77),(141,49),(156,49),(185,78),(161,66),(163,73),(146,59),(135,72),(136,65)], .white.opacity(0.94))
                    }
                    fill([(0,120),(53,93),(96,111),(135,89),(165,101),(231,73),(260,83),(260,134),(0,134)], sea.opacity(0.29))
                    fill([(0,130),(89,115),(140,109),(181,119),(216,97),(260,89),(260,135),(0,135)], sea.opacity(0.58))
                    fill([(152,130),(201,117),(227,116),(246,104),(260,103),(260,130)], ink.opacity(0.68))
                    for (x, y, s): (CGFloat, CGFloat, CGFloat) in [(166,26,5), (184,20,4), (104,45,3.5)] {
                        var bird = Path()
                        bird.move(to: CGPoint(x: x-s, y: y-2))
                        bird.addQuadCurve(to: CGPoint(x: x, y: y+1), control: CGPoint(x: x-1, y: y-2))
                        bird.addQuadCurve(to: CGPoint(x: x+s, y: y-3), control: CGPoint(x: x+1, y: y-2))
                        context.stroke(bird, with: .color(night ? .white : ink), lineWidth: 1)
                    }
                }

                wash(125, 176, [sea.opacity(0.42), sea.opacity(0.88)])
                for i in 0..<35 {
                    line(CGFloat(i * 67 % 243), CGFloat(128 + i * 19 % 47), CGFloat(4 + i * 37 % 25), .white.opacity(0.38))
                }
                for i in 0..<9 {
                    let width = CGFloat(33 - i * 3)
                    line(sunX - width / 2 + CGFloat(i * 7 % 8), CGFloat(126 + i * 4), width, sun.opacity(0.62), 1.5)
                }
                if water {
                    fill([(157,134),(224,132),(214,141),(169,141)], ink)
                    fill([(190,49),(191,130),(155,130)], .white)
                    fill([(194,62),(222,125),(194,129)], .white.opacity(0.85))
                    fill([(190,49),(190,129),(180,127)], ink.opacity(0.09))
                    line(191, 46, 1.5, ink, 89)
                    fill([(192,46),(206,50),(192,54)], Color(red: 0.97, green: 0.39, blue: 0.22))
                    line(163, 135, 54, .white.opacity(0.78))
                    line(169, 143, 48, ink.opacity(0.39), 2)
                    line(177, 147, 30, ink.opacity(0.27), 1.5)
                    line(132, 142, 34, .white.opacity(0.86), 1.5)
                } else if !city {
                    let red = Color(red: 0.85, green: 0.26, blue: 0.18)
                    for x: CGFloat in [179, 219] {
                        line(x, 96, 5, red, 48)
                        line(x, 135, 5, ink, 10)
                        line(x, 147, 5, red.opacity(0.4), 20)
                    }
                    line(170, 109, 63, red, 3)
                    line(199, 99, 5, red, 11)
                    fill([(164,94),(201,98),(239,94),(234,101),(201,103),(169,101)], red)
                    fill([(161,91),(201,95),(242,91),(238,96),(201,99),(165,96)], ink)
                }
            }
            .frame(width: 260, height: 176)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.1), location: 0.24),
                                         .init(color: .black, location: 0.62)], startPoint: .leading, endPoint: .trailing))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
