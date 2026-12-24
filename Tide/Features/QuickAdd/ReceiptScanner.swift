import PDFKit
import PhotosUI
import SwiftUI
import TideKit
import UniformTypeIdentifiers
import Vision
#if os(iOS)
import VisionKit
#endif

/// A scanned receipt: what was read from it and the photo to keep.
struct ScannedReceipt {
    var details: ReceiptDetails
    var imageData: Data?
}

/// Reads receipts on the iPhone: the document camera (or a photo), text
/// recognition with Vision, then `ReceiptParser`. Nothing is uploaded.
enum ReceiptReader {
    /// Text lines, top to bottom.
    static func lines(in image: UIImage) async -> [String] {
        guard let cgImage = image.cgImage else { return [] }
        return await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["de-DE", "en-US"]
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation(of: image))
            try? handler.perform([request])
            let observations = request.results ?? []
            // Group words on the same line (similar height), then left to right.
            let sorted = observations.sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            var rows: [[VNRecognizedTextObservation]] = []
            for observation in sorted {
                if let last = rows.last?.first, abs(last.boundingBox.midY - observation.boundingBox.midY) < last.boundingBox.height * 0.5 {
                    rows[rows.count - 1].append(observation)
                } else {
                    rows.append([observation])
                }
            }
            return rows.map { row in
                row.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                    .compactMap { $0.topCandidates(1).first?.string }
                    .joined(separator: " ")
            }
        }.value
    }

    static func read(_ image: UIImage) async -> ScannedReceipt {
        let lines = await lines(in: image)
        return ScannedReceipt(details: ReceiptParser.parse(lines), imageData: compressed(image))
    }

    /// JPEG, at most 1600 px on the long side.
    static func compressed(_ image: UIImage) -> Data? {
        let longest = max(image.size.width, image.size.height)
        let scale = min(1, 1600 / max(longest, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.drawUpright(in: CGRect(origin: .zero, size: size)) }
        return resized.jpegData(compressionQuality: 0.7)
    }

    static func orientation(of image: UIImage) -> CGImagePropertyOrientation {
        #if os(iOS)
        cgOrientation(image.imageOrientation)
        #else
        .up
        #endif
    }

    #if os(iOS)
    static func cgOrientation(_ orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .upMirrored: .upMirrored
        case .downMirrored: .downMirrored
        case .leftMirrored: .leftMirrored
        case .rightMirrored: .rightMirrored
        @unknown default: .up
        }
    }
    #endif
}

/// Choose the camera or a photo, then read the receipt.
struct ReceiptScanSheet: View {
    var onResult: (ScannedReceipt) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showsCamera = false
    @State private var photo: PhotosPickerItem?
    @State private var reading = false
    @State private var failed = false
    @State private var choosingFile = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "doc.text.viewfinder")
                    .font(.system(size: 48, weight: .semibold))
                    .foregroundStyle(TidePalette.accent(for: .calm))
                    .padding(.top, 24)
                Text("Scan a receipt").font(.title2.weight(.bold))
                Text("Tides reads the total, date and shop on your iPhone and fills them in. The photo is kept with the transaction.")
                    .font(.subheadline)
                    .foregroundStyle(TidePalette.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                if reading {
                    ProgressView("Reading…").padding()
                } else {
                    VStack(spacing: 10) {
                        #if os(iOS)
                        if VNDocumentCameraViewController.isSupported {
                            Button {
                                showsCamera = true
                            } label: {
                                Label("Scan with camera", systemImage: "camera.fill").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glassProminent)
                            .controlSize(.large)
                        }
                        #endif
                        PhotosPicker(selection: $photo, matching: .images) {
                            Label("Choose a photo", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                        Button {
                            choosingFile = true
                        } label: {
                            Label("Choose a PDF or image file", systemImage: "doc.richtext").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                    }
                    .padding(.horizontal, 24)
                }
                Spacer()
            }
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
            }
            .alert("Nothing could be read", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Try again with the whole receipt in view and good light.")
            }
        }
        .presentationDetents([.medium])
        #if os(iOS)
        .tideFullScreenCover(isPresented: $showsCamera) {
            DocumentCamera { image in
                showsCamera = false
                if let image { read(image) }
            }
            .ignoresSafeArea()
        }
        #endif
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.pdf, .image]) { result in
            guard case .success(let url) = result else { return }
            if let image = Self.image(from: url) { read(image) } else { failed = true }
        }
        .onChange(of: photo) {
            guard let photo else { return }
            Task {
                if let data = try? await photo.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    read(image)
                } else {
                    failed = true
                }
            }
        }
    }

    /// The picture in an image file, or the first page of a PDF.
    private static func image(from url: URL) -> UIImage? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if url.pathExtension.lowercased() == "pdf" {
            guard let page = PDFDocument(url: url)?.page(at: 0) else { return nil }
            let box = page.bounds(for: .mediaBox)
            guard box.width > 0, box.height > 0 else { return nil }
            // About 2000 px on the long side reads small print well.
            let scale = 2000 / max(box.width, box.height)
            return page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    private func read(_ image: UIImage) {
        reading = true
        Task {
            let result = await ReceiptReader.read(image)
            reading = false
            if result.details.total == nil && result.details.merchant == nil && result.details.date == nil {
                failed = true
            } else {
                onResult(result)
                dismiss()
            }
        }
    }
}

#if os(iOS)
/// VisionKit's document camera (edge detection, perspective correction).
struct DocumentCamera: UIViewControllerRepresentable {
    var onFinish: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onFinish: (UIImage?) -> Void
        init(onFinish: @escaping (UIImage?) -> Void) { self.onFinish = onFinish }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            onFinish(scan.pageCount > 0 ? scan.imageOfPage(at: 0) : nil)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            onFinish(nil)
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            onFinish(nil)
        }
    }
}
#endif

/// The receipt photo, full screen with zoom.
struct ReceiptPhotoView: View {
    let data: Data
    var onDelete: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false

    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                if let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .containerRelativeFrame(.horizontal)
                }
            }
            .background(Color.black)
            .navigationTitle("Receipt")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                if onDelete != nil {
                    ToolbarItem(placement: .destructiveAction) {
                        Button("Delete photo", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                    }
                }
            }
            .confirmationDialog("Delete the receipt photo?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete photo", role: .destructive) {
                    onDelete?()
                    dismiss()
                }
            } message: {
                Text("The transaction stays.")
            }
        }
    }
}
