#if canImport(AppKit)
import AppKit
import SwiftUI

/// A value entered in an in-shelf action form.
public enum FormValue: Equatable, Sendable {
    case text(String)
    case number(Double)
    case bool(Bool)
    case choice(String)
    case folder(URL?)

    public var string: String {
        switch self {
        case .text(let s), .choice(let s): s
        case .number(let n): n.formatted()
        case .bool(let b): b ? "true" : "false"
        case .folder(let u): u?.path ?? ""
        }
    }
    public var double: Double? { if case .number(let n) = self { return n }; return Double(string) }
    public var bool: Bool { if case .bool(let b) = self { return b }; return false }
    public var url: URL? { if case .folder(let u) = self { return u }; return nil }
}

/// One field in an in-shelf form (G9).
public struct FormField: Identifiable, Sendable {
    public enum Kind: Sendable {
        case text(placeholder: String, secure: Bool)
        case number(range: ClosedRange<Double>, step: Double, suffix: String)
        case choice([(id: String, title: String)])
        case toggle
        case folder
    }

    public let id: String
    public let label: String
    public let kind: Kind
    public let initial: FormValue
    /// Only shown when this other toggle/choice field has the given value.
    public let visibleWhen: (field: String, equals: FormValue)?

    public init(_ id: String, _ label: String, _ kind: Kind, initial: FormValue,
                visibleWhen: (field: String, equals: FormValue)? = nil) {
        self.id = id
        self.label = label
        self.kind = kind
        self.initial = initial
        self.visibleWhen = visibleWhen
    }
}

/// Options an action needs before it runs, shown inside the shelf, which stays open while the user
/// switches apps (Dropover 5.3).
@MainActor
public final class ActionForm: Identifiable {
    public let id = UUID()
    public let title: String
    public let subtitle: String
    public let primaryTitle: String
    public let fields: [FormField]
    /// Optional live preview text (batch rename).
    public let preview: (([String: FormValue]) -> String)?
    public let onSubmit: ([String: FormValue]) -> Void
    public var onCancel: () -> Void = {}

    public init(title: String, subtitle: String, primaryTitle: String = "Continue", fields: [FormField],
                preview: (([String: FormValue]) -> String)? = nil, onSubmit: @escaping ([String: FormValue]) -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.primaryTitle = primaryTitle
        self.fields = fields
        self.preview = preview
        self.onSubmit = onSubmit
    }

    /// Height the shelf grows to for this form.
    public var preferredSize: CGSize {
        CGSize(width: 340, height: CGFloat(86 + fields.count * 38 + (preview == nil ? 0 : 96)))
    }
}

/// A running action: progress and cancel (the "Uploading…" state).
@MainActor
@Observable
public final class ActionProgress {
    public var title: String
    public var fraction: Double?
    public var onCancel: (() -> Void)?
    public init(title: String, fraction: Double? = nil, onCancel: (() -> Void)? = nil) {
        self.title = title
        self.fraction = fraction
        self.onCancel = onCancel
    }
}

struct ActionFormView: View {
    let form: ActionForm
    let close: () -> Void
    @State private var values: [String: FormValue] = [:]
    /// Q4: the first text field takes focus, so the form can be filled in and Tabbed through by keyboard.
    @FocusState private var focused: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                CircleButton(systemImage: "chevron.left", label: "Cancel") { form.onCancel(); close() }
                    .keyboardShortcut(.cancelAction)
                VStack(alignment: .leading, spacing: 1) {
                    Text(form.title).font(.headline).lineLimit(1)
                    Text(form.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button(form.primaryTitle) { form.onSubmit(current); close() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
            Form {
                ForEach(form.fields.filter(isVisible)) { field in row(field) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            if let preview = form.preview {
                ScrollView {
                    Text(preview(current))
                        .font(.caption.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(height: 80)
                .padding(8)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(12)
        .onAppear {
            for f in form.fields where values[f.id] == nil { values[f.id] = f.initial }
            DispatchQueue.main.async { focusFirstField() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            if focused == nil { focusFirstField() }
        }
    }

    private func focusFirstField() {
        focused = form.fields.filter(isVisible).first {
            if case .text = $0.kind { return true }
            if case .number = $0.kind { return true }
            return false
        }?.id
    }

    private var current: [String: FormValue] {
        var v = Dictionary(uniqueKeysWithValues: form.fields.map { ($0.id, $0.initial) })
        v.merge(values) { _, new in new }
        return v
    }

    private func isVisible(_ field: FormField) -> Bool {
        guard let rule = field.visibleWhen else { return true }
        return current[rule.field] == rule.equals
    }

    private func binding(_ field: FormField) -> Binding<FormValue> {
        Binding(get: { values[field.id] ?? field.initial }, set: { values[field.id] = $0 })
    }

    @ViewBuilder private func row(_ field: FormField) -> some View {
        let value = binding(field)
        switch field.kind {
        case .text(let placeholder, let secure):
            let text = Binding(get: { value.wrappedValue.string }, set: { value.wrappedValue = .text($0) })
            if secure { SecureField(field.label, text: text, prompt: Text(placeholder)).focused($focused, equals: field.id) }
            else { TextField(field.label, text: text, prompt: Text(placeholder)).focused($focused, equals: field.id) }
        case .number(let range, let step, let suffix):
            let number = Binding(get: { value.wrappedValue.double ?? range.lowerBound }, set: { value.wrappedValue = .number($0) })
            LabeledContent(field.label) {
                HStack(spacing: 4) {
                    TextField("", value: number, format: .number).frame(width: 64).multilineTextAlignment(.trailing)
                        .focused($focused, equals: field.id)
                    Stepper("", value: number, in: range, step: step).labelsHidden()
                    if !suffix.isEmpty { Text(suffix).foregroundStyle(.secondary) }
                }
            }
        case .choice(let options):
            Picker(field.label, selection: Binding(get: { value.wrappedValue.string }, set: { value.wrappedValue = .choice($0) })) {
                ForEach(options, id: \.id) { Text($0.title).tag($0.id) }
            }
        case .toggle:
            Toggle(field.label, isOn: Binding(get: { value.wrappedValue.bool }, set: { value.wrappedValue = .bool($0) }))
        case .folder:
            LabeledContent(field.label) {
                Button(value.wrappedValue.url?.lastPathComponent ?? "Choose…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.canCreateDirectories = true
                    if panel.runModal() == .OK { value.wrappedValue = .folder(panel.url) }
                }
            }
        }
    }
}

struct ProgressShelfView: View {
    let progress: ActionProgress
    var body: some View {
        VStack(spacing: 10) {
            Text(progress.title).font(.callout.weight(.medium)).multilineTextAlignment(.center)
            if let fraction = progress.fraction {
                ProgressView(value: fraction).frame(width: 120)
            } else {
                ProgressView().controlSize(.small)
            }
            if let cancel = progress.onCancel {
                Button("Cancel", action: cancel).buttonStyle(.glass).controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}
#endif
