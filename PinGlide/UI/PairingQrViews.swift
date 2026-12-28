import SwiftUI

struct QrGridPoint: Equatable, Hashable, Sendable {
  let row: Int
  let column: Int
}

/// Pure geometry for Core's row-major `QrMatrix` so rendering stays a crisp vector shape.
struct QrMatrixLayout: Equatable, Sendable {
  let width: Int
  let darkModules: [QrGridPoint]

  init?(matrix: QrMatrix) {
    let width = Int(matrix.width)
    guard width > 0, width <= 512, matrix.modules.count >= width * width else {
      return nil
    }
    self.width = width
    var points: [QrGridPoint] = []
    matrix.modules.withUnsafeBytes { rawBuffer in
      let bytes = rawBuffer.bindMemory(to: UInt8.self)
      for index in 0..<(width * width) where bytes[index] != 0 {
        points.append(
          QrGridPoint(row: index / width, column: index % width)
        )
      }
    }
    darkModules = points
  }

  /// Quiet zone matches the approved prototype's 12/160 viewBox margin.
  static func moduleGridRect(in bounds: CGRect) -> CGRect {
    let side = min(bounds.width, bounds.height)
    let origin = CGPoint(
      x: bounds.midX - side / 2, y: bounds.midY - side / 2)
    let inset = side * (12.0 / 160.0)
    return CGRect(
      x: origin.x + inset, y: origin.y + inset,
      width: side - inset * 2, height: side - inset * 2
    )
  }

  func moduleRect(row: Int, column: Int, in bounds: CGRect) -> CGRect {
    let grid = Self.moduleGridRect(in: bounds)
    let moduleWidth = grid.width / CGFloat(width)
    let moduleHeight = grid.height / CGFloat(width)
    return CGRect(
      x: grid.minX + CGFloat(column) * moduleWidth,
      y: grid.minY + CGFloat(row) * moduleHeight,
      width: moduleWidth,
      height: moduleHeight
    )
  }

  func darkRects(in bounds: CGRect) -> [CGRect] {
    darkModules.map { moduleRect(row: $0.row, column: $0.column, in: bounds) }
  }
}

struct QrMatrixShape: Shape {
  let layout: QrMatrixLayout

  func path(in rect: CGRect) -> Path {
    var path = Path()
    for module in layout.darkModules {
      path.addRect(layout.moduleRect(row: module.row, column: module.column, in: rect))
    }
    return path
  }
}

struct QrMatrixView: View {
  let matrix: QrMatrix

  private static let foreground = Color(
    red: Double(0x1B) / 255, green: Double(0x30) / 255, blue: Double(0x2B) / 255)

  var body: some View {
    Group {
      if let layout = QrMatrixLayout(matrix: matrix) {
        QrMatrixShape(layout: layout)
          .fill(Self.foreground)
      } else {
        Color.clear
      }
    }
    .frame(width: 152, height: 152)
    .accessibilityLabel("QR code")
    .accessibilityIdentifier("pairing.qr")
  }
}

struct QRLoadingSkeletonTiming {
  static let cycle: TimeInterval = 1.5
  static let delays: [TimeInterval] = [0, 0.25, 0.5]

  static func opacity(
    elapsed: TimeInterval, delay: TimeInterval, reduceMotion: Bool
  ) -> Double {
    if reduceMotion { return 1 }
    let shifted = elapsed - delay
    guard shifted > 0 else { return 0.25 }
    let phase = shifted.truncatingRemainder(dividingBy: cycle) / cycle
    return 0.625 - 0.375 * cos(2 * .pi * phase)
  }
}

struct QRLoadingSkeletonView: View {
  let reduceMotion: Bool

  private static let color = Color(
    red: Double(0x5B) / 255, green: Double(0xB4) / 255, blue: Double(0x9C) / 255)

  private struct SkeletonShape {
    let rect: CGRect
    let radius: CGFloat
    let filled: Bool
  }

  private static let groups: [[SkeletonShape]] = [
    [
      SkeletonShape(rect: CGRect(x: 14, y: 14, width: 38, height: 38), radius: 7, filled: false),
      SkeletonShape(rect: CGRect(x: 25, y: 25, width: 16, height: 16), radius: 4, filled: true),
      SkeletonShape(rect: CGRect(x: 72, y: 24, width: 10, height: 10), radius: 2.5, filled: true),
      SkeletonShape(rect: CGRect(x: 88, y: 76, width: 10, height: 10), radius: 2.5, filled: true),
      SkeletonShape(rect: CGRect(x: 96, y: 118, width: 10, height: 10), radius: 2.5, filled: true),
    ],
    [
      SkeletonShape(rect: CGRect(x: 108, y: 14, width: 38, height: 38), radius: 7, filled: false),
      SkeletonShape(rect: CGRect(x: 119, y: 25, width: 16, height: 16), radius: 4, filled: true),
      SkeletonShape(rect: CGRect(x: 88, y: 42, width: 10, height: 10), radius: 2.5, filled: true),
      SkeletonShape(rect: CGRect(x: 112, y: 72, width: 10, height: 10), radius: 2.5, filled: true),
      SkeletonShape(rect: CGRect(x: 122, y: 106, width: 10, height: 10), radius: 2.5, filled: true),
    ],
    [
      SkeletonShape(rect: CGRect(x: 14, y: 108, width: 38, height: 38), radius: 7, filled: false),
      SkeletonShape(rect: CGRect(x: 25, y: 119, width: 16, height: 16), radius: 4, filled: true),
      SkeletonShape(rect: CGRect(x: 68, y: 68, width: 10, height: 10), radius: 2.5, filled: true),
      SkeletonShape(rect: CGRect(x: 72, y: 108, width: 10, height: 10), radius: 2.5, filled: true),
      SkeletonShape(rect: CGRect(x: 122, y: 130, width: 10, height: 10), radius: 2.5, filled: true),
    ],
  ]

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
      Canvas { canvas, size in
        var context = canvas
        let scale = min(size.width / 160, size.height / 160)
        context.translateBy(
          x: (size.width - 160 * scale) / 2, y: (size.height - 160 * scale) / 2)
        context.scaleBy(x: scale, y: scale)
        let elapsed = timeline.date.timeIntervalSinceReferenceDate
        for (index, group) in Self.groups.enumerated() {
          let opacity = QRLoadingSkeletonTiming.opacity(
            elapsed: elapsed, delay: QRLoadingSkeletonTiming.delays[index],
            reduceMotion: reduceMotion)
          context.drawLayer { layer in
            layer.opacity = opacity
            for shape in group {
              let path = Path(roundedRect: shape.rect, cornerRadius: shape.radius)
              if shape.filled {
                layer.fill(path, with: .color(Self.color))
              } else {
                layer.stroke(path, with: .color(Self.color), lineWidth: 2.5)
              }
            }
          }
        }
      }
    }
    .frame(width: 152, height: 152)
    .accessibilityHidden(true)
  }
}

struct StageCheckmarkView: View {
  var body: some View {
    ZStack {
      Circle().fill(PinGlideColor.brandSoft)
      CheckmarkShape()
        .stroke(
          PinGlideColor.brandText,
          style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round)
        )
        .frame(width: 32, height: 32)
    }
    .frame(width: 68, height: 68)
  }
}

struct CheckmarkShape: Shape {
  func path(in rect: CGRect) -> Path {
    let scaleX = rect.width / 28
    let scaleY = rect.height / 28
    var path = Path()
    path.move(to: CGPoint(x: 5 * scaleX, y: 14.5 * scaleY))
    path.addLine(to: CGPoint(x: 11.2 * scaleX, y: 20.5 * scaleY))
    path.addLine(to: CGPoint(x: 23 * scaleX, y: 8.5 * scaleY))
    return path
  }
}

struct StageProblemMarkView: View {
  var body: some View {
    ZStack {
      Circle().fill(PinGlideColor.dangerSoft)
      Text("!")
        .font(.system(size: 32, weight: .bold))
        .foregroundStyle(PinGlideColor.dangerText)
    }
    .frame(width: 68, height: 68)
  }
}
