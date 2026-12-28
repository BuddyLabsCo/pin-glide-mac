import AppKit
import SwiftUI

struct WelcomeIllustrationTiming {
  static let loopDuration: TimeInterval = 6.4

  private struct PhoneState {
    let opacity: Double
    let offsetY: Double
  }

  private struct NotificationState {
    let opacity: Double
    let offset: CGSize
    let scale: Double
  }

  private struct FlightState {
    let opacity: Double
    let distance: Double
    let scale: Double
  }

  struct Frame: Equatable {
    let phoneOpacity: Double
    let phoneOffsetY: Double
    let notificationOpacity: Double
    let notificationOffset: CGSize
    let notificationScale: Double
    let flightOpacity: Double
    let flightPoint: CGPoint
    let flightScale: Double
  }

  static func phase(at date: Date) -> Double {
    let remainder = date.timeIntervalSinceReferenceDate.truncatingRemainder(
      dividingBy: loopDuration)
    return remainder < 0 ? remainder / loopDuration + 1 : remainder / loopDuration
  }

  static func frame(phase: Double, settled: Bool) -> Frame {
    if settled {
      return Frame(
        phoneOpacity: 1,
        phoneOffsetY: 0,
        notificationOpacity: 1,
        notificationOffset: .zero,
        notificationScale: 1,
        flightOpacity: 0,
        flightPoint: bezierPoint(distance: 0),
        flightScale: 0.8
      )
    }
    let phone = phoneState(phase)
    let notification = notificationState(phase)
    let flight = flightState(phase)
    return Frame(
      phoneOpacity: phone.opacity,
      phoneOffsetY: phone.offsetY,
      notificationOpacity: notification.opacity,
      notificationOffset: notification.offset,
      notificationScale: notification.scale,
      flightOpacity: flight.opacity,
      flightPoint: bezierPoint(distance: flight.distance),
      flightScale: flight.scale
    )
  }

  static func bezierPoint(distance: Double) -> CGPoint {
    let t = distance
    let inverse = 1 - t
    let x = inverse * inverse * 88 + 2 * inverse * t * 198 + t * t * 302
    let y = inverse * inverse * 106 + 2 * inverse * t * 10 + t * t * 98
    return CGPoint(x: x, y: y)
  }

  private static func phoneState(_ phase: Double) -> PhoneState {
    if phase < 0.04 || phase >= 0.94 { return PhoneState(opacity: 0, offsetY: 0) }
    if phase < 0.12 {
      let progress = (phase - 0.04) / 0.08
      return PhoneState(opacity: progress, offsetY: -6 * (1 - progress))
    }
    if phase < 0.86 { return PhoneState(opacity: 1, offsetY: 0) }
    let progress = (phase - 0.86) / 0.08
    return PhoneState(opacity: 1 - progress, offsetY: 0)
  }

  private static func notificationState(
    _ phase: Double
  ) -> NotificationState {
    if phase < 0.34 {
      return NotificationState(
        opacity: 0, offset: CGSize(width: 12, height: -6), scale: 0.92)
    }
    if phase < 0.42 {
      let progress = (phase - 0.34) / 0.08
      return NotificationState(
        opacity: progress,
        offset: CGSize(width: 12 * (1 - progress), height: -6 * (1 - progress)),
        scale: 0.92 + 0.08 * progress
      )
    }
    if phase < 0.86 { return NotificationState(opacity: 1, offset: .zero, scale: 1) }
    if phase < 0.94 {
      let progress = (phase - 0.86) / 0.08
      return NotificationState(
        opacity: 1 - progress,
        offset: CGSize(width: 8 * progress, height: 0),
        scale: 1 - 0.04 * progress
      )
    }
    return NotificationState(
      opacity: 0, offset: CGSize(width: 8, height: 0), scale: 0.96)
  }

  private static func flightState(
    _ phase: Double
  ) -> FlightState {
    if phase < 0.14 { return FlightState(opacity: 0, distance: 0, scale: 0.8) }
    if phase < 0.18 {
      let progress = (phase - 0.14) / 0.04
      return FlightState(opacity: progress, distance: 0, scale: 0.8 + 0.2 * progress)
    }
    if phase < 0.35 {
      let progress = (phase - 0.18) / 0.17
      return FlightState(opacity: 1, distance: progress, scale: 1)
    }
    if phase < 0.39 {
      let progress = (phase - 0.35) / 0.04
      return FlightState(opacity: 1 - progress, distance: 1, scale: 1 - 0.15 * progress)
    }
    return FlightState(opacity: 0, distance: 1, scale: 0.85)
  }
}

struct WelcomeIllustrationView: View {
  typealias Frame = WelcomeIllustrationTiming.Frame

  let localization: LocalizationController
  let reduceMotion: Bool

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
      Canvas { canvas, size in
        var context = canvas
        draw(&context, size: size, date: timeline.date)
      }
    }
    .frame(maxWidth: .infinity)
    .frame(height: 196)
    .clipShape(RoundedRectangle(cornerRadius: PinGlideRadius.displayFrame, style: .continuous))
    .accessibilityHidden(true)
  }

  private struct Palette {
    let orb: Color
    let secondaryOrb: Color
    let ring: Color
    let surface: Color
    let screen: Color
    let card: Color
    let code: Color
    let macBar: Color
    let notch: Color
    let base: Color
    let label: Color
    let checkBackground: Color
    let checkStroke: Color
  }

  private var palette: Palette {
    if colorScheme == .dark {
      return Palette(
        orb: color(0x133A35), secondaryOrb: color(0x184742), ring: color(0x438A7C),
        surface: color(0x1B2E2B), screen: color(0x112220), card: color(0x233633),
        code: color(0xE7F7F4), macBar: color(0x1A302D), notch: color(0x0D1716),
        base: color(0x2C443F), label: color(0x9AB5AF),
        checkBackground: color(0x45DBC9, alpha: 0.18), checkStroke: color(0x45DBC9)
      )
    }
    return Palette(
      orb: color(0xDDF3EA), secondaryOrb: color(0xCDEEE4), ring: color(0x8EB5A6),
      surface: color(0xF7FFFB), screen: color(0xEAF6F0), card: color(0xFFFFFF),
      code: color(0x15362E), macBar: color(0xD7EBE3), notch: color(0x223430),
      base: color(0xC8DED5), label: color(0x4B6660), checkBackground: color(0xE2F3EB),
      checkStroke: color(0x006B60)
    )
  }

  private func draw(_ context: inout GraphicsContext, size: CGSize, date: Date) {
    let scale = min(size.width / 384, size.height / 226)
    let offsetX = (size.width - 384 * scale) / 2
    let offsetY = (size.height - 226 * scale) / 2
    context.translateBy(x: offsetX, y: offsetY)
    context.scaleBy(x: scale, y: scale)

    let palette = palette
    let settled = reduceMotion
    let frame = WelcomeIllustrationTiming.frame(
      phase: WelcomeIllustrationTiming.phase(at: date), settled: settled)

    drawBackdrop(&context, palette: palette)
    drawPhone(&context, palette: palette, frame: frame)
    drawMacBook(&context, palette: palette)
    drawFlight(&context, frame: frame)
    drawNotification(&context, palette: palette, frame: frame)
  }

  private func drawBackdrop(_ context: inout GraphicsContext, palette: Palette) {
    context.fill(
      Path(ellipseIn: CGRect(x: 16, y: 20, width: 352, height: 192)),
      with: .color(palette.orb.opacity(0.78))
    )
    context.fill(
      Path(ellipseIn: CGRect(x: 248, y: 10, width: 108, height: 108)),
      with: .color(palette.secondaryOrb.opacity(0.7))
    )
    var arc = Path()
    arc.move(to: CGPoint(x: 88, y: 106))
    arc.addQuadCurve(to: CGPoint(x: 302, y: 98), control: CGPoint(x: 198, y: 10))
    context.stroke(
      arc,
      with: .color(palette.ring),
      style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [3, 8])
    )
  }

  private func drawPhone(_ context: inout GraphicsContext, palette: Palette, frame: Frame) {
    context.fill(
      Path(roundedRect: CGRect(x: 24, y: 66, width: 102, height: 122), cornerRadius: 16),
      with: .color(palette.surface)
    )
    context.stroke(
      Path(roundedRect: CGRect(x: 24, y: 66, width: 102, height: 122), cornerRadius: 16),
      with: .color(palette.ring), lineWidth: 1.4
    )
    context.fill(
      Path(roundedRect: CGRect(x: 31, y: 73, width: 88, height: 108), cornerRadius: 11),
      with: .color(palette.screen)
    )
    context.fill(
      Path(roundedRect: CGRect(x: 44, y: 83, width: 28, height: 3.5), cornerRadius: 2),
      with: .color(palette.ring.opacity(0.5))
    )
    context.fill(
      Path(roundedRect: CGRect(x: 40, y: 138, width: 54, height: 5), cornerRadius: 2.5),
      with: .color(palette.ring.opacity(0.35))
    )
    context.fill(
      Path(roundedRect: CGRect(x: 40, y: 150, width: 38, height: 5), cornerRadius: 2.5),
      with: .color(palette.ring.opacity(0.25))
    )

    let bubbleY = 96 + frame.phoneOffsetY
    context.drawLayer { layer in
      layer.opacity = frame.phoneOpacity
      layer.fill(
        Path(roundedRect: CGRect(x: 36, y: bubbleY, width: 78, height: 30), cornerRadius: 8),
        with: .color(color(0x006B60))
      )
      var envelope = Path()
      envelope.addRect(CGRect(x: 45, y: bubbleY + 10, width: 13, height: 10))
      envelope.move(to: CGPoint(x: 45, y: bubbleY + 10))
      envelope.addLine(to: CGPoint(x: 51.5, y: bubbleY + 15))
      envelope.addLine(to: CGPoint(x: 58, y: bubbleY + 10))
      layer.stroke(envelope, with: .color(.white), lineWidth: 1.4)
      layer.fill(
        Path(
          roundedRect: CGRect(x: 64, y: bubbleY + 10, width: 40, height: 3.5), cornerRadius: 1.7),
        with: .color(color(0xE6FFF6))
      )
      layer.fill(
        Path(
          roundedRect: CGRect(x: 64, y: bubbleY + 18, width: 26, height: 3.5), cornerRadius: 1.7),
        with: .color(color(0x98DCC9))
      )
    }
  }

  private func drawMacBook(_ context: inout GraphicsContext, palette: Palette) {
    context.fill(
      Path(roundedRect: CGRect(x: 166, y: 76, width: 184, height: 114), cornerRadius: 11),
      with: .color(palette.surface)
    )
    context.stroke(
      Path(roundedRect: CGRect(x: 166, y: 76, width: 184, height: 114), cornerRadius: 11),
      with: .color(palette.ring), lineWidth: 1.4
    )
    context.fill(
      Path(roundedRect: CGRect(x: 172, y: 82, width: 172, height: 101), cornerRadius: 7),
      with: .color(palette.screen)
    )
    context.fill(
      Path(roundedRect: CGRect(x: 172, y: 82, width: 172, height: 10), cornerRadius: 3),
      with: .color(palette.macBar)
    )
    context.fill(
      Path(roundedRect: CGRect(x: 242, y: 82, width: 32, height: 6), cornerRadius: 2.5),
      with: .color(palette.notch)
    )
    context.fill(
      Path(roundedRect: CGRect(x: 148, y: 189, width: 220, height: 9), cornerRadius: 4.5),
      with: .color(palette.base)
    )
    context.stroke(
      Path(roundedRect: CGRect(x: 148, y: 189, width: 220, height: 9), cornerRadius: 4.5),
      with: .color(palette.ring), lineWidth: 1.2
    )
    context.fill(
      Path(roundedRect: CGRect(x: 236, y: 189, width: 44, height: 3.5), cornerRadius: 2),
      with: .color(palette.ring.opacity(0.5))
    )
  }

  private func drawFlight(_ context: inout GraphicsContext, frame: Frame) {
    guard frame.flightOpacity > 0.001 else { return }
    context.drawLayer { layer in
      layer.opacity = frame.flightOpacity
      layer.translateBy(x: frame.flightPoint.x, y: frame.flightPoint.y)
      layer.scaleBy(x: frame.flightScale, y: frame.flightScale)
      layer.fill(
        Path(roundedRect: CGRect(x: -14, y: -14, width: 28, height: 28), cornerRadius: 8),
        with: .color(color(0x006B60))
      )
      var envelope = Path()
      envelope.addRect(CGRect(x: -7, y: -4, width: 14, height: 9))
      envelope.move(to: CGPoint(x: -7, y: -4))
      envelope.addLine(to: CGPoint(x: 0, y: 1))
      envelope.addLine(to: CGPoint(x: 7, y: -4))
      layer.stroke(envelope, with: .color(.white), lineWidth: 1.5)
    }
  }

  private func drawNotification(_ context: inout GraphicsContext, palette: Palette, frame: Frame) {
    guard frame.notificationOpacity > 0.001 else { return }
    context.drawLayer { layer in
      layer.opacity = frame.notificationOpacity
      layer.translateBy(
        x: frame.notificationOffset.width + 283, y: frame.notificationOffset.height + 132)
      layer.scaleBy(x: frame.notificationScale, y: frame.notificationScale)
      layer.translateBy(x: -283, y: -132)

      let card = Path(roundedRect: CGRect(x: 206, y: 98, width: 154, height: 68), cornerRadius: 12)
      layer.fill(card, with: .color(palette.card))
      layer.stroke(card, with: .color(palette.ring), lineWidth: 1.1)

      let label = Text(localization.localized("welcome.illustration.new_sms"))
        .font(.system(size: 11, weight: .semibold))
      layer.draw(
        layer.resolve(label.foregroundStyle(palette.label)),
        at: CGPoint(x: 245, y: 112), anchor: .topLeading)

      let code = Text("482913")
        .font(.system(size: 23, weight: .bold, design: .monospaced))
      layer.draw(
        layer.resolve(code.foregroundStyle(palette.code)),
        at: CGPoint(x: 217, y: 130), anchor: .topLeading)

      layer.fill(
        Path(ellipseIn: CGRect(x: 326, y: 133, width: 22, height: 22)),
        with: .color(palette.checkBackground)
      )
      var check = Path()
      check.move(to: CGPoint(x: 332, y: 144))
      check.addLine(to: CGPoint(x: 335.5, y: 147.5))
      check.addLine(to: CGPoint(x: 342, y: 141))
      layer.stroke(
        check, with: .color(palette.checkStroke),
        style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
      )

      let iconRect = CGRect(x: 217, y: 109, width: 22, height: 22)
      let icon = Image(nsImage: NSApp.applicationIconImage)
      layer.drawLayer { iconLayer in
        iconLayer.clip(to: Path(roundedRect: iconRect, cornerRadius: 5))
        iconLayer.draw(iconLayer.resolve(icon), in: iconRect)
      }
    }
  }

  private func color(_ value: UInt32, alpha: Double = 1) -> Color {
    PinGlideColor.fixed(value, opacity: CGFloat(alpha))
  }
}
