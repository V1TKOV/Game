import SwiftUI
import RealityKit
import ARKit
import UIKit
import simd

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
    @Published var shotCount = 0
    @Published var capturing = false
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
            shotCount = 0
            capturing = false
            let active = session
            Task {
                for await count in active.numberOfShotsTakenUpdates {
                    guard self.session === active else { break }
                    self.shotCount = count
                }
            }
            mode = .scanning
            status = "Направь камеру на сцену, затем нажми «Начать скан области»"
        } catch { status = error.localizedDescription }
    }
    func finish() {
        guard session.numberOfShotsTaken > 0 else { status = "Сначала сними объект"; return }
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
        session.finish()
    }
    func beginCapture() {
        guard session.state == .ready else {
            status = "Подожди, пока камера подготовит скан"
            return
        }
        session.startCapturing()
        capturing = true
        status = "СКАН ИДЁТ · двигайся медленно, снимай стол и окружение с разных высот"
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
            var configuration = PhotogrammetrySession.Configuration()
            configuration.ignoreBoundingBox = true
            configuration.isObjectMaskingEnabled = false
            let job = try PhotogrammetrySession(input: scan.folder.appendingPathComponent("Images"), configuration: configuration)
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
    @State private var scanPulse = false
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("PHOTO → SPACE").font(.caption.bold()).foregroundStyle(.mint)
                Spacer()
                if data.mode != .home { Button("Главная") { data.mode = .home } }
            }.padding(.horizontal)
            if data.mode == .scanning {
                ZStack(alignment: .top) {
                    ObjectCaptureView(session: data.session).hideObjectReticle(true)
                    if data.capturing {
                        HStack(spacing: 9) {
                            Circle().fill(.red).frame(width: 11, height: 11)
                                .scaleEffect(scanPulse ? 1.45 : 0.75)
                                .opacity(scanPulse ? 1 : 0.45)
                                .onAppear {
                                    withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                                        scanPulse = true
                                    }
                                }
                            Text("СКАНИРОВАНИЕ ИДЁТ · \(data.shotCount) кадров")
                                .font(.caption.bold())
                        }
                        .padding(12)
                        .background(.black.opacity(0.78), in: Capsule())
                        .padding(.top, 14)
                        .accessibilityLabel("Сканирование идёт, снято \(data.shotCount) кадров")
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(data.capturing ? "Снимков: \(data.shotCount) · обойди стол со всех сторон" : "Скан ещё не идёт")
                HStack {
                    Button("Начать скан области") { data.beginCapture() }.disabled(data.capturing)
                    Button("Завершить скан") { data.finish() }.disabled(!data.capturing || data.shotCount == 0)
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
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) {
            config.frameSemantics.insert(.personSegmentationWithDepth)
        }
        view.session.run(config)
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.place(_:))))
        context.coordinator.attach(to: view)
        return view
    }
    func updateUIView(_ view: ARView, context: Context) { context.coordinator.parent = self }
    final class Coordinator: NSObject {
        var parent: ARScene
        private weak var view: ARView?
        private var placed: AnchorEntity?
        private let ring = UIView()
        private let dot = UIView()
        private var displayLink: CADisplayLink?
        init(_ parent: ARScene) { self.parent = parent }
        deinit { displayLink?.invalidate() }
        func attach(to view: ARView) {
            self.view = view
            ring.isUserInteractionEnabled = false
            ring.layer.borderWidth = 2
            ring.layer.borderColor = UIColor.white.withAlphaComponent(0.6).cgColor
            ring.backgroundColor = UIColor.white.withAlphaComponent(0.08)
            view.addSubview(ring)
            dot.backgroundColor = .white
            dot.isUserInteractionEnabled = false
            dot.bounds.size = CGSize(width: 6, height: 6)
            dot.layer.cornerRadius = 3
            view.addSubview(dot)
            let link = CADisplayLink(target: self, selector: #selector(updateReticle))
            link.preferredFramesPerSecond = 20
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        private func target(in view: ARView) -> ARRaycastResult? {
            let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            return view.raycast(from: center, allowing: .existingPlaneGeometry, alignment: .horizontal).first
                ?? view.raycast(from: center, allowing: .estimatedPlane, alignment: .horizontal).first
        }
        @objc private func updateReticle() {
            guard let view, view.bounds.width > 0 else { return }
            let hit = target(in: view)
            let distance = hit.map { result -> Float in
                let camera = view.session.currentFrame?.camera.transform.columns.3 ?? SIMD4<Float>(0, 0, 0, 1)
                return simd_distance(SIMD3<Float>(camera.x, camera.y, camera.z),
                                     SIMD3<Float>(result.worldTransform.columns.3.x, result.worldTransform.columns.3.y, result.worldTransform.columns.3.z))
            } ?? 2
            let diameter = CGFloat(min(110, max(28, 75 / max(0.3, distance))))
            ring.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            ring.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            ring.layer.cornerRadius = diameter / 2
            ring.layer.borderColor = (hit == nil ? UIColor.white.withAlphaComponent(0.5) : UIColor.systemMint).cgColor
            dot.center = ring.center
        }
        @objc func place(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? ARView, let scan = parent.selected else { return }
            guard let hit = target(in: view) else {
                parent.status = "Прицел не нашёл горизонтальную поверхность. Поводи камерой и попробуй снова."
                return
            }
            do {
                let model = try ModelEntity.loadModel(contentsOf: scan.model)
                model.generateCollisionShapes(recursive: true)
                let bounds = model.visualBounds(relativeTo: model)
                model.position.y = -bounds.min.y
                var upright = matrix_identity_float4x4
                upright.columns.3 = hit.worldTransform.columns.3
                let anchor = AnchorEntity(world: upright)
                anchor.addChild(model)
                placed?.removeFromParent()
                view.scene.addAnchor(anchor)
                placed = anchor
                view.installGestures([.translation, .rotation, .scale], for: model)
                parent.status = "Сцена размещена. Для нового места наведи прицел и коснись экрана."
            } catch { parent.status = "Модель не открылась: \(error.localizedDescription)" }
        }
    }
}
