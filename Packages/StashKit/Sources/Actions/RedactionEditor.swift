#if canImport(AppKit)
import AppKit
import SwiftUI

/// Redact Text (4.7): click recognised words to black them out (Smart Redact), drag across lines to
/// redact a run of words, or draw boxes anywhere (Manual). Saves "name (redacted).png".
@MainActor
enum RedactionEditor {
    private static var windows: [NSWindow] = []

    static func open(_ url: URL, completion: @escaping @MainActor (URL?) -> Void) {
        guard let image = NSImage(contentsOf: url) else { completion(nil); return }
        let model = RedactionModel(url: url, image: image)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Redact “\(url.lastPathComponent)”"
        window.isReleasedWhenClosed = false
        let finish: @MainActor (URL?) -> Void = { output in
            window.close()
            windows.removeAll { $0 === window }
            completion(output)
        }
        window.contentView = NSHostingView(rootView: RedactionView(model: model, finish: finish))
        window.center()
        windows.append(window)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        model.detect()
    }
}

@MainActor
@Observable
final class RedactionModel {
    let url: URL
    let image: NSImage
    var words: [CGRect] = []          // normalised, origin bottom-left
    var redactedWords: Set<Int> = []
    var manual: [CGRect] = []
    var smart = true
    var color: Color = .black
    var detecting = true
    var error: String?

    init(url: URL, image: NSImage) {
        self.url = url
        self.image = image
    }

    func detect() {
        let url = url
        Task { @MainActor in
            let result = await Task.detached { try FileProcessing.wordBoxes(in: url) }.result
            detecting = false
            switch result {
            case .success(let boxes): words = boxes
            case .failure: smart = false
            }
        }
    }

    var allBoxes: [CGRect] { redactedWords.sorted().map { words[$0] } + manual }
}

struct RedactionView: View {
    @Bindable var model: RedactionModel
    let finish: @MainActor (URL?) -> Void
    @State private var dragStart: CGPoint?
    @State private var dragRect: CGRect?
    @State private var lineDragIndices: Set<Int> = []

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Mode", selection: $model.smart) {
                    Text("Smart Redact").tag(true)
                    Text("Manual").tag(false)
                }
                .pickerStyle(.segmented)
                .fixedSize()
                ColorPicker("Color", selection: $model.color).labelsHidden()
                if model.detecting { ProgressView().controlSize(.small); Text("Finding text…").foregroundStyle(.secondary) }
                Spacer()
                Button("Undo") {
                    if !model.manual.isEmpty { model.manual.removeLast() } else if let last = model.redactedWords.max() { model.redactedWords.remove(last) }
                }
                .disabled(model.allBoxes.isEmpty)
                Button("Cancel") { finish(nil) }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(model.allBoxes.isEmpty)
            }
            .padding(10)
            GeometryReader { geo in
                let fit = fitted(in: geo.size)
                ZStack(alignment: .topLeading) {
                    Image(nsImage: model.image).resizable().frame(width: fit.width, height: fit.height)
                    ForEach(Array(model.words.enumerated()), id: \.offset) { index, box in
                        let r = viewRect(box, in: fit)
                        Rectangle()
                            .fill(model.redactedWords.contains(index) ? model.color : Color.accentColor.opacity(model.smart ? 0.12 : 0))
                            .frame(width: r.width, height: r.height)
                            .offset(x: r.minX, y: r.minY)
                            .allowsHitTesting(false)
                    }
                    ForEach(Array(model.manual.enumerated()), id: \.offset) { _, box in
                        let r = viewRect(box, in: fit)
                        Rectangle().fill(model.color).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                    }
                    if let dragRect {
                        Rectangle().stroke(Color.accentColor, lineWidth: 2)
                            .frame(width: dragRect.width, height: dragRect.height).offset(x: dragRect.minX, y: dragRect.minY)
                    }
                }
                .frame(width: fit.width, height: fit.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in changed(g, fit: fit) }
                    .onEnded { g in ended(g, fit: fit) })
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .padding(12)
        }
        .frame(minWidth: 520, minHeight: 380)
    }

    private func fitted(in size: CGSize) -> CGSize {
        let s = model.image.size
        guard s.width > 0, s.height > 0 else { return size }
        let scale = min(size.width / s.width, size.height / s.height)
        return CGSize(width: s.width * scale, height: s.height * scale)
    }

    /// Normalised (bottom-left) → view (top-left) coordinates.
    private func viewRect(_ box: CGRect, in fit: CGSize) -> CGRect {
        CGRect(x: box.minX * fit.width, y: (1 - box.maxY) * fit.height, width: box.width * fit.width, height: box.height * fit.height)
    }

    private func normalised(_ r: CGRect, in fit: CGSize) -> CGRect {
        CGRect(x: r.minX / fit.width, y: 1 - r.maxY / fit.height, width: r.width / fit.width, height: r.height / fit.height)
    }

    private func wordIndex(at p: CGPoint, fit: CGSize) -> Int? {
        model.words.indices.first { viewRect(model.words[$0], in: fit).insetBy(dx: -2, dy: -2).contains(p) }
    }

    private func changed(_ g: DragGesture.Value, fit: CGSize) {
        if model.smart, !model.words.isEmpty {
            // Click-and-drag across lines redacts every word between start and current point.
            let rect = CGRect(x: min(g.startLocation.x, g.location.x), y: min(g.startLocation.y, g.location.y),
                              width: abs(g.location.x - g.startLocation.x), height: abs(g.location.y - g.startLocation.y))
            if rect.height > 6 {
                lineDragIndices = Set(model.words.indices.filter {
                    let r = viewRect(model.words[$0], in: fit)
                    return r.maxY >= rect.minY && r.minY <= rect.maxY
                })
            }
        } else {
            dragRect = CGRect(x: min(g.startLocation.x, g.location.x), y: min(g.startLocation.y, g.location.y),
                              width: abs(g.location.x - g.startLocation.x), height: abs(g.location.y - g.startLocation.y))
        }
    }

    private func ended(_ g: DragGesture.Value, fit: CGSize) {
        if model.smart, !model.words.isEmpty {
            if !lineDragIndices.isEmpty {
                model.redactedWords.formUnion(lineDragIndices)
            } else if let i = wordIndex(at: g.location, fit: fit) {
                if model.redactedWords.contains(i) { model.redactedWords.remove(i) } else { model.redactedWords.insert(i) }
            }
            lineDragIndices = []
        } else if let rect = dragRect {
            if rect.width < 4 || rect.height < 4 {
                // A click removes the manual box under it.
                model.manual.removeAll { viewRect($0, in: fit).contains(g.location) }
            } else {
                model.manual.append(normalised(rect, in: fit))
            }
            dragRect = nil
        }
    }

    private func save() {
        let url = model.url, boxes = model.allBoxes
        let cg = NSColor(model.color).usingColorSpace(.sRGB)?.cgColor ?? CGColor(gray: 0, alpha: 1)
        let color = SendableColor(cg)
        Task { @MainActor in
            let result = await Task.detached { try FileProcessing.renderRedactions(of: url, boxes: boxes, color: color.color) }.result
            switch result {
            case .success(let out): finish(out)
            case .failure(let error): model.error = error.localizedDescription
            }
        }
    }
}

private struct SendableColor: @unchecked Sendable {
    let color: CGColor
    init(_ color: CGColor) { self.color = color }
}
#endif
