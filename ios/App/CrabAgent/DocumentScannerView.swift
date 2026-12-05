import PDFKit
import SwiftUI
import UIKit
import VisionKit

/// System multi-page document scanner (`VNDocumentCameraViewController`) that
/// combines scanned pages into a temporary PDF ready for `importDocument` + OCR
/// (upgrade design Phase 1.2).
struct DocumentScannerView: UIViewControllerRepresentable {
    let onScanPDF: @MainActor (URL) -> Void
    let onError: @MainActor (String) -> Void
    @Environment(\.dismiss) private var dismiss

    static var isSupported: Bool {
        VNDocumentCameraViewController.isSupported
    }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onScanPDF: onScanPDF, onError: onError, dismiss: dismiss)
    }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate, @unchecked Sendable {
        let onScanPDF: @MainActor (URL) -> Void
        let onError: @MainActor (String) -> Void
        let dismiss: DismissAction

        init(onScanPDF: @escaping @MainActor (URL) -> Void, onError: @escaping @MainActor (String) -> Void, dismiss: DismissAction) {
            self.onScanPDF = onScanPDF
            self.onError = onError
            self.dismiss = dismiss
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            let dismissAction = dismiss
            MainActor.assumeIsolated { dismissAction() }
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: any Error) {
            let msg = error.localizedDescription
            let report = onError
            let dismissAction = dismiss
            MainActor.assumeIsolated {
                report("扫描文稿失败：\(msg)")
                dismissAction()
            }
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            let pdf = PDFDocument()
            for index in 0..<scan.pageCount {
                let image = scan.imageOfPage(at: index)
                if let page = PDFPage(image: image) {
                    pdf.insert(page, at: index)
                }
            }
            let stamp = DateFormatter.scanStamp.string(from: Date())
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("扫描文稿-\(stamp).pdf")
            let ok = pdf.write(to: url)
            let onPDF = onScanPDF
            let report = onError
            let dismissAction = dismiss
            MainActor.assumeIsolated {
                if ok {
                    onPDF(url)
                } else {
                    report("无法生成扫描 PDF。")
                }
                dismissAction()
            }
        }
    }
}

/// Camera capture wrapper returning JPEG data for multimodal Vision chat
/// (upgrade design Phase 1.3).
struct CameraPhotoPicker: UIViewControllerRepresentable {
    let onCapture: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, dismiss: dismiss)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture: (Data) -> Void
        let dismiss: DismissAction

        init(onCapture: @escaping (Data) -> Void, dismiss: DismissAction) {
            self.onCapture = onCapture
            self.dismiss = dismiss
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            dismiss()
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage,
               let data = image.jpegData(compressionQuality: 0.9) {
                onCapture(data)
            }
            dismiss()
        }
    }
}

private extension DateFormatter {
    static let scanStamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMdd-HHmmss"
        return f
    }()
}
