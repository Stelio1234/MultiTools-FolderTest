import SwiftUI
import UniformTypeIdentifiers

/// Apple's own picker, since SwiftUI's version is unreliable on iPhone.
struct DocumentPicker: UIViewControllerRepresentable {
    enum Mode { case folder, modpack, save(URL) }
    let mode: Mode
    let done: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker: UIDocumentPickerViewController
        switch mode {
        case .folder: picker = .init(forOpeningContentTypes: [.folder], asCopy: false)
        case .modpack: picker = .init(forOpeningContentTypes: [UTType(filenameExtension: "mrpack") ?? .data, .zip], asCopy: true)
        case .save(let url): picker = .init(forExporting: [url], asCopy: true)
        }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let done: (URL?) -> Void
        init(done: @escaping (URL?) -> Void) { self.done = done }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(urls.first) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { done(nil) }
    }
}
