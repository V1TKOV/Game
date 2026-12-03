import SwiftUI
import RealityKit
import ARKit
import UIKit

@main struct PortalApp: App {
    var body: some SwiftUI.Scene { WindowGroup { PortalScreen() } }
}

struct Scan: Identifiable {
    let folder: URL
    var id: String { folder.lastPathComponent }
    var model: URL { folder.appendingPathComponent("model.usdz") }
    var cover: URL { folder.appendingPathComponent("cover.jpg") }
}

@MainActor final class PortalData: ObservableObject {
    enum Mode { case home, scanning, cover, processing, placing }
    @Published var mode: Mode = .home
    @Published var status = "Сканируй предмет с разных сторон"
    @Published var scans: [Scan] = []
    @Published var selected: Scan?
    @Published var progress = 0.0
    @Published var session = ObjectCaptureSession()
    private var current: Scan?
    private var builder: PhotogrammetrySession?
    init() { refresh() }
    private var root: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Scans")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    func refresh() {
        scans = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .map { Scan(folder: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.model.path) && FileManager.default.fileExists(atPath: $0.cover.path) }
    }
    func start() {
        guard ObjectCaptureSession.isSupported && PhotogrammetrySession.isSupported else {
            status = "Сканирование на этом iPhone не поддерживается: нужен совместимый LiDAR."
            return
        }
        let scan = Scan(folder: root.appendingPathComponent(UUID().uuidString))
        let images = scan.folder.appendingPathComponent("Images")
        do {
            try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
            current = scan
            session = ObjectCaptureSession()
            session.start(imagesDirectory: images, configuration: .init())
            mode = .scanning
            status = "Наведи камеру на предмет и обойди его"
        } catch { status = error.localizedDescription }
    }
    func finish() {
        guard session.numberOfShotsTaken > 0 else { status = "Сначала сними объект"; return }
        session.finish()
        status = "Сохраняю снимки…"
        Task {
            for await state in session.stateUpdates {
                if state == .completed {
                    mode = .cover
                    status = "Сделай фото для обложки"
                    break
                }
                if case .failed(let error) = state {
                    mode = .home
                    status = "Ошибка сканирования: \(error.localizedDescription)"
                    break
                }
            }
        }
    }
    func saveCover(_ image: UIImage) {
        guard let scan = current, let jpeg = image.jpegData(compressionQuality: 0.85) else { return }
        do {
            try jpeg.write(to: scan.cover)
            mode = .processing
            status = "Создаю цветную 3D-модель…"
            Task { await reconstruct(scan) }
        } catch { status = error.localizedDescription }
    }
    private func reconstruct(_ scan: Scan) async {
        do {
            let job = try PhotogrammetrySession(input: scan.folder.appendingPathComponent("Images"))
            builder = job
            try job.process(requests: [.modelFile(url: scan.model, detail: .reduced)])
            for try await output in job.outputs {
                switch output {
                case .requestProgress(_, let value): progress = value
                case .requestError(_, let error): throw error
                case .processingComplete:
                    guard FileManager.default.fileExists(atPath: scan.model.path) else { throw NSError(domain: "Portal", code: 1) }
                    builder = nil
                    current = nil
                    refresh()
                    selected = scan
                    mode = .placing
                    status = "Нажми на обложку, затем коснись поверхности"
                    return
                default: break
                }
            }
        } catch {
            builder = nil
            mode = .home
            status = "Не удалось собрать модель: \(error.localizedDescription)"
        }
    }
}

struct PortalScreen: View {
    @StateObject private var data = PortalData()
    @State private var camera = false
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("PHOTO → SPACE").font(.caption.bold()).foregroundStyle(.mint)
                Spacer()
                if data.mode != .home { Button("Главная") { data.mode = .home } }
            }.padding(.horizontal)
            if data.mode == .scanning {
                ObjectCaptureView(session: data.session).frame(maxWidth: .infinity, maxHeight: .infinity)
                Text("Снимков: \(data.session.numberOfShotsTaken)")
                HStack {
                    Button("Найти объект") { _ = data.session.startDetecting() }
                    Button("Снимать") { data.session.startCapturing() }
                    Button("Завершить скан") { data.finish() }
                }.buttonStyle(.borderedProminent)
            } else if data.mode == .placing {
                ARScene(selected: $data.selected, status: $data.status).frame(maxWidth: .infinity, maxHeight: .infinity)
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(data.scans) { scan in
                            Button {
                                data.selected = scan
                                data.status = "Коснись места в кадре для размещения скана"
                            } label: {
                                if let image = UIImage(contentsOfFile: scan.cover.path) {
                                    Image(uiImage: image).resizable().scaledToFill()
                                        .frame(width: 100, height: 85).clipped().cornerRadius(10)
                                }
                            }
                        }
                    }.padding(.horizontal)
                }.frame(height: 105)
            } else if data.mode == .cover {
                Spacer()
                Text("Скан готов. Сделай фотографию для обложки.")
                Button("Сделать фото") { camera = true }.buttonStyle(.borderedProminent)
                Spacer()
            } else if data.mode == .processing {
                Spacer()
                ProgressView(value: data.progress).padding()
                Text("Сборка модели: \(Int(data.progress * 100))%")
                Spacer()
            } else {
                Spacer()
                Image(systemName: "cube.transparent").font(.system(size: 70)).foregroundStyle(.mint)
                Button("Отсканировать пространство") { data.start() }.buttonStyle(.borderedProminent)
                Button("Открыть AR-камеру") { data.mode = .placing }.buttonStyle(.bordered)
                Text("Сохранённых сканов: \(data.scans.count)")
                Spacer()
            }
            Text(data.status).font(.footnote).multilineTextAlignment(.center).padding(.horizontal)
        }
        .padding(.vertical)
        .background(Color(red: 0.025, green: 0.048, blue: 0.077))
        .preferredColorScheme(.dark)
        .sheet(isPresented: $camera) { CoverCamera { data.saveCover($0) } }
    }
}

struct CoverCamera: UIViewControllerRepresentable {
    let done: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ view: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CoverCamera
        init(_ parent: CoverCamera) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.done(image) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

struct ARScene: UIViewRepresentable {
    @Binding var selected: Scan?
    @Binding var status: String
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero)
        view.automaticallyConfigureSession = false
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) { config.sceneReconstruction = .mesh }
        view.session.run(config)
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.place(_:))))
        return view
    }
    func updateUIView(_ view: ARView, context: Context) { context.coordinator.parent = self }
    final class Coordinator: NSObject {
        var parent: ARScene
        init(_ parent: ARScene) { self.parent = parent }
        @objc func place(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? ARView, let scan = parent.selected else { return }
            guard let hit = view.raycast(from: gesture.location(in: view), allowing: .estimatedPlane, alignment: .any).first else {
                parent.status = "Поводи камерой вокруг поверхности и коснись ещё раз"
                return
            }
            do {
                let model = try ModelEntity.loadModel(contentsOf: scan.model)
                model.generateCollisionShapes(recursive: true)
                let anchor = AnchorEntity(world: hit.worldTransform)
                anchor.addChild(model)
                view.scene.addAnchor(anchor)
                view.installGestures([.translation, .rotation, .scale], for: model)
                parent.status = "3D-скан размещён. Перемещай и масштабируй пальцами."
            } catch { parent.status = "Модель не открылась: \(error.localizedDescription)" }
        }
    }
}
