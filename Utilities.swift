import SwiftUI
import AppKit
@preconcurrency import AVFoundation
import UniformTypeIdentifiers

@MainActor final class ShelfModel: ObservableObject {
    @Published var files: [URL] = []
    func add(_ url: URL) { if url.isFileURL && !files.contains(url) { files.append(url) } }
}
struct ShelfView: View {
    @ObservedObject var shelf: ShelfModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if shelf.files.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.system(size: 19)).foregroundStyle(.cyan)
                        .frame(width: 36, height: 36)
                        .background(.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Drop files here").font(.system(size: 13, weight: .semibold))
                        Text("Temporary shelf").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                }.padding(10)
                 .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
                 .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [4, 4])) }
            } else {
                ScrollView {
                    ForEach(shelf.files, id: \.self) { url in
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 22,height: 22)
                            Button(url.lastPathComponent) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                                .buttonStyle(.plain).lineLimit(1)
                                .onDrag { NSItemProvider(object: url as NSURL) }
                            Spacer()
                            Button { shelf.files.removeAll { $0 == url } } label: { Image(systemName: "xmark.circle") }
                                .buttonStyle(.plain).help("Remove from shelf")
                        }.padding(6)
                    }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .onDrop(of: [UTType.fileURL.identifier], isTargeted: nil) { providers in
                for provider in providers {
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        guard let url else { return }
                        Task { @MainActor in shelf.add(url) }
                    }
                }
                return true
            }
    }
}

@MainActor final class MirrorModel: ObservableObject {
    @Published var ready = false
    @Published var message = "Check your camera before a call."
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "NotchDesk.camera")
    func start() {
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                message = "Camera access is unavailable. Enable it in System Settings."; return
            }
            guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device) else {
                message = "No camera available."; return
            }
            if session.inputs.isEmpty, session.canAddInput(input) { session.addInput(input) }
            ready = true
            let capture = session
            queue.async { capture.startRunning() }
        }
    }
    func stop() { let capture = session; queue.async { capture.stopRunning() }; ready = false }
}
private final class PreviewSurface: NSView {
    let preview = AVCaptureVideoPreviewLayer()
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer?.addSublayer(preview); preview.videoGravity = .resizeAspect }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); preview.frame = bounds }
}
private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    var square: Bool
    func makeNSView(context: Context) -> PreviewSurface {
        let view = PreviewSurface(); view.preview.session = session
        if let connection = view.preview.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false; connection.isVideoMirrored = true
        }
        return view
    }
    func updateNSView(_ view: PreviewSurface, context: Context) {
        view.preview.videoGravity = square ? .resizeAspectFill : .resizeAspect
    }
}
struct MirrorView: View {
    @StateObject private var camera = MirrorModel()
    @AppStorage("mirror.square") private var square = false
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Mirror").font(.headline)
                Spacer()
                Picker("Shape", selection: $square) {
                    Text("Rectangle").tag(false)
                    Text("Square").tag(true)
                }.pickerStyle(.segmented).frame(width: 260)
            }
            if camera.ready {
                CameraPreview(session: camera.session, square: square)
                    .aspectRatio(square ? 1 : 16.0 / 9.0, contentMode: .fit)
                    .background(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            else {
                Image(systemName: "camera").font(.system(size: 28)).foregroundStyle(.cyan)
                Text(camera.message).font(.system(size: 13))
                Button("Start mirror") { camera.start() }.buttonStyle(.bordered)
            }
            Text("Live preview · Nothing is recorded").font(.system(size: 10)).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).onDisappear { camera.stop() }
    }
}
