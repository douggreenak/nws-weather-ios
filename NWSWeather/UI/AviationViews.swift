import SwiftUI

/// One aviation product shown twice, side by side on wide screens and stacked on phones: the raw text exactly as issued,
/// and the same product read out in plain English.
struct AviationTextBlock: View {
    let title: String
    var subtitle: String?
    let raw: String
    let plain: [AvLine]
    var collapsedLines = 14
    @Environment(\.horizontalSizeClass) private var hsc
    @State private var expanded = false

    private var rawLines: [Substring] { raw.split(separator: "\n", omittingEmptySubsequences: false) }
    private var long: Bool { rawLines.count > collapsedLines || plain.count > collapsedLines }

    private var plainView: some View {
        VStack(alignment: .leading, spacing: 6) {
            label("In plain English")
            ForEach(expanded ? plain : Array(plain.prefix(collapsedLines))) { l in
                switch l.kind {
                case .heading: Text(l.text).font(.system(size: 15, weight: .bold)).padding(.top, 4)
                case .zone: Text(l.text).font(.system(size: 13, weight: .semibold)).foregroundStyle(.cyan).padding(.top, 4)
                case .text: Text(l.text).font(.system(size: 14)).foregroundStyle(.white.opacity(0.92)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var rawView: some View {
        VStack(alignment: .leading, spacing: 6) {
            label("Raw text")
            Text((expanded ? rawLines : Array(rawLines.prefix(collapsedLines))).joined(separator: "\n"))
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(.white.opacity(0.85))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(0.28)))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func label(_ s: String) -> some View { Text(s.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.5).foregroundStyle(.white.opacity(0.55)) }

    var body: some View {
        Block(title: title, footnote: subtitle) {
            if hsc == .regular { HStack(alignment: .top, spacing: 16) { plainView; rawView } }
            else { VStack(alignment: .leading, spacing: 14) { plainView; rawView } }
            if long {
                Button { withAnimation(.snappy) { expanded.toggle() } } label: { Text(expanded ? "Show less" : "Show full text").font(.system(size: 14, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(.cyan)
            }
        }
    }
}
