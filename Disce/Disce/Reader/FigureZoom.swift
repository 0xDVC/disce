import SwiftUI

/// A figure opened large: it grows out of its own place on the page over a quiet wash of the page colour,
/// with its caption under it, and shrinks back to the same place on a click, Esc or a page turn.
struct FigureZoom: View {
    let model: ReaderModel
    let figure: Figure
    let size: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Centred with room for the caption, at twice the image's own size or as large as the window allows if that is
    /// less. A figure sharp at any size that is a thumbnail's size on the page or more (100 points across) fills the
    /// window; one of 40 points or less, an icon, still opens at twice its size, and one between opens part of the
    /// way from that to the window, so figures of like size open alike.
    private var target: CGRect {
        let w = max(figure.image.size.width, 1), h = max(figure.image.size.height, 1)
        let captionRoom: CGFloat = figure.caption.isEmpty ? 0 : 64
        let fit = min((size.width - 96) / w, (size.height - 96 - captionRoom) / h)
        let reasonable = figure.scalable ? min(max((max(w, h) - 40) / 60, 0), 1) : 0
        let scale = fit > 2 ? 2 + (fit - 2) * reasonable : fit
        let fw = w * scale, fh = h * scale
        return CGRect(x: (size.width - fw) / 2, y: (size.height - fh - captionRoom) / 2, width: fw, height: fh)
    }

    /// On a dark page a drawing keeps the look the page gives it (`ReaderScript`'s invert(.88) and light ground).
    @ViewBuilder private var picture: some View {
        let image = Image(nsImage: figure.image).resizable().interpolation(.high)
        switch model.dark ? figure.drawing : nil {
        case .lines: image.colorInvert().contrast(0.76).hueRotation(.degrees(180))
        case .other: image.background(Color(white: 0.95).padding(-6))
        case nil: image
        }
    }

    var body: some View {
        let open = model.figureOpen
        let r = open || reduceMotion ? target : figure.from
        let captionWidth = min(size.width - 96, max(target.width, 360))
        ZStack(alignment: .topLeading) {
            Rectangle().fill(model.paper)
                .opacity(open ? 1 : 0)
            picture
                .frame(width: r.width, height: r.height)
                // A drawing has no edges to lift off the page, only ink, which a shadow would smudge.
                .shadow(color: .black.opacity(open && figure.drawing == nil ? 0.1 : 0), radius: 24, y: 10)
                .offset(x: r.minX, y: r.minY)
                .opacity(reduceMotion && !open ? 0 : 1)
            if !figure.caption.isEmpty {
                Text(figure.caption)
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).lineLimit(3)
                    .frame(width: captionWidth)
                    .offset(x: (size.width - captionWidth) / 2, y: target.maxY + 16)
                    .opacity(open ? 1 : 0)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { model.closeFigure() }
        .onAppear { withAnimation(.spring(duration: 0.36, bounce: 0)) { model.figureOpen = true } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(figure.caption.isEmpty ? "Figure" : figure.caption)
        .accessibilityAddTraits(.isImage)
    }
}
