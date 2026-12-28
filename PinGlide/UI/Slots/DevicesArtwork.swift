import SwiftUI

struct DevicesHeroIllustration: View {
  var body: some View {
    Canvas { context, size in
      context.scaleBy(x: size.width / 128, y: size.height / 66)
      let stroke = PinGlideColor.brandText
      let backdrop = Path(
        roundedRect: CGRect(x: 8, y: 3, width: 112, height: 60),
        cornerRadius: 30,
        style: .continuous
      )
      context.fill(backdrop, with: .color(PinGlideColor.brandSoft))
      drawLaptop(in: &context, stroke: stroke)
      drawPhone(in: &context, stroke: stroke)
      drawPlus(in: &context)
    }
    .frame(width: 124, height: 62)
    .accessibilityHidden(true)
  }

  private func drawLaptop(in context: inout GraphicsContext, stroke: Color) {
    let screen = Path(
      roundedRect: CGRect(x: 18, y: 14, width: 54, height: 34),
      cornerRadius: 5,
      style: .continuous
    )
    context.fill(screen, with: .color(PinGlideColor.cardBackground))
    context.stroke(screen, with: .color(stroke), style: StrokeStyle(lineWidth: 2))
    var base = Path()
    base.move(to: CGPoint(x: 12, y: 51))
    base.addLine(to: CGPoint(x: 78, y: 51))
    context.stroke(
      base,
      with: .color(stroke),
      style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
    )
  }

  private func drawPhone(in context: inout GraphicsContext, stroke: Color) {
    let phone = Path(
      roundedRect: CGRect(x: 85, y: 20, width: 24, height: 38),
      cornerRadius: 5,
      style: .continuous
    )
    context.fill(phone, with: .color(PinGlideColor.cardBackground))
    context.stroke(phone, with: .color(stroke), style: StrokeStyle(lineWidth: 2))
    var home = Path()
    home.move(to: CGPoint(x: 94, y: 52))
    home.addLine(to: CGPoint(x: 100, y: 52))
    context.stroke(
      home,
      with: .color(stroke),
      style: StrokeStyle(lineWidth: 1.8, lineCap: .round)
    )
  }

  private func drawPlus(in context: inout GraphicsContext) {
    let dot = Path(ellipseIn: CGRect(x: 65, y: 25, width: 24, height: 24))
    context.fill(dot, with: .color(PinGlideColor.brand))
    var plus = Path()
    plus.move(to: CGPoint(x: 72, y: 37))
    plus.addLine(to: CGPoint(x: 82, y: 37))
    plus.move(to: CGPoint(x: 77, y: 32))
    plus.addLine(to: CGPoint(x: 77, y: 42))
    context.stroke(
      plus,
      with: .color(.white),
      style: StrokeStyle(lineWidth: 2, lineCap: .round)
    )
  }
}

struct SenderPhoneIcon: View {
  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 3, style: .continuous)
        .stroke(PinGlideColor.brandText, lineWidth: 1.6)
        .frame(width: 13, height: 19)
      Capsule()
        .fill(PinGlideColor.brandText)
        .frame(width: 4, height: 1.5)
        .offset(y: 6.5)
    }
    .frame(width: 16, height: 18)
    .accessibilityHidden(true)
  }
}
