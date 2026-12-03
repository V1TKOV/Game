import UIKit
import AVFoundation
import PhotosUI

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = PortalController()
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}

final class PortalController: UIViewController, PHPickerViewControllerDelegate {
    private let cameraBox = UIView()
    private let stage = UIView()
    private let photo = UIImageView()
    private let caption = UILabel()
    private let hint = UILabel()
    private let throwButton = UIButton(type: .system)
    private let cameraButton = UIButton(type: .system)
    private let session = AVCaptureSession()
    private let cameraQueue = DispatchQueue(label: "com.v1tkov.arphotoportal.camera")
    private var preview: AVCaptureVideoPreviewLayer?
    private var photoRequest = UUID()
    private var cameraReady = false
    private let accent = UIColor(red: 0.46, green: 0.97, blue: 0.83, alpha: 1)

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = UIColor(red: 0.025, green: 0.048, blue: 0.077, alpha: 1)
        let scroll = UIScrollView()
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 14
        view.addSubview(scroll)
        scroll.addSubview(stack)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safe.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -22),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -36)
        ])
        let tag = label("AR PHOTO PORTAL · 001", 12, .bold, accent)
        let title = label("Брось фотографию в пространство", 32, .bold, .white)
        stack.addArrangedSubview(tag)
        stack.addArrangedSubview(title)
        stage.backgroundColor = UIColor(red: 0.04, green: 0.085, blue: 0.12, alpha: 1)
        stage.layer.cornerRadius = 20
        stage.layer.borderColor = accent.withAlphaComponent(0.28).cgColor
        stage.layer.borderWidth = 1
        stage.clipsToBounds = true
        stack.addArrangedSubview(stage)
        stage.heightAnchor.constraint(equalTo: stage.widthAnchor, multiplier: 0.93).isActive = true
        stage.addSubview(cameraBox)
        stage.addSubview(photo)
        stage.addSubview(hint)
        for item in [cameraBox, photo, hint] { item.translatesAutoresizingMaskIntoConstraints = false }
        photo.contentMode = .scaleAspectFit
        photo.isAccessibilityElement = true
        photo.accessibilityLabel = "Выбранная фотография"
        hint.text = "◌\nВыбери фотографию объекта"
        hint.font = .systemFont(ofSize: 18, weight: .semibold)
        hint.textAlignment = .center
        hint.numberOfLines = 0
        hint.textColor = .white
        NSLayoutConstraint.activate([
            cameraBox.topAnchor.constraint(equalTo: stage.topAnchor),
            cameraBox.bottomAnchor.constraint(equalTo: stage.bottomAnchor),
            cameraBox.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
            cameraBox.trailingAnchor.constraint(equalTo: stage.trailingAnchor),
            photo.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
            photo.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
            photo.widthAnchor.constraint(equalTo: stage.widthAnchor, multiplier: 0.85),
            photo.heightAnchor.constraint(equalTo: stage.heightAnchor, multiplier: 0.85),
            hint.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
            hint.leadingAnchor.constraint(equalTo: stage.leadingAnchor, constant: 12),
            hint.trailingAnchor.constraint(equalTo: stage.trailingAnchor, constant: -12)
        ])
        caption.text = "Камера выключена. Можно выбрать фото."
        caption.font = .systemFont(ofSize: 13, weight: .medium)
        caption.textColor = accent
        caption.numberOfLines = 0
        stack.addArrangedSubview(caption)
        let pickButton = UIButton(type: .system)
        let resetButton = UIButton(type: .system)
        configure(cameraButton, "Открыть камеру", #selector(openCamera))
        configure(pickButton, "Выбрать фото", #selector(pickPhoto))
        configure(throwButton, "Бросить в AR ↗", #selector(throwPhoto), prominent: true)
        configure(resetButton, "Сбросить", #selector(resetPhoto))
        throwButton.isEnabled = false
        [row(cameraButton, pickButton), row(throwButton, resetButton)].forEach { stack.addArrangedSubview($0) }
        stack.addArrangedSubview(label("Это прототип: фото анимируется поверх камеры, без 3D-реконструкции и привязки к комнате.", 13, .regular, .secondaryLabel))
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = cameraBox.bounds
    }

    private func label(_ text: String, _ size: CGFloat, _ weight: UIFont.Weight, _ color: UIColor) -> UILabel {
        let item = UILabel()
        item.text = text
        item.numberOfLines = 0
        item.font = .systemFont(ofSize: size, weight: weight)
        item.textColor = color
        return item
    }

    private func row(_ a: UIView, _ b: UIView) -> UIStackView {
        let result = UIStackView(arrangedSubviews: [a, b])
        result.spacing = 10
        result.distribution = .fillEqually
        return result
    }

    private func configure(_ button: UIButton, _ title: String, _ action: Selector, prominent: Bool = false) {
        var appearance: UIButton.Configuration = prominent ? .filled() : .tinted()
        appearance.title = title
        appearance.baseBackgroundColor = accent
        appearance.baseForegroundColor = prominent ? .black : accent
        appearance.cornerStyle = .medium
        button.configuration = appearance
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    @objc private func openCamera() {
        cameraButton.isEnabled = false
        AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if allowed {
                    self.startCamera()
                } else {
                    self.caption.text = "Нет доступа к камере. Фото всё равно можно выбрать."
                    self.cameraButton.isEnabled = true
                }
            }
        }
    }

    private func startCamera() {
        cameraQueue.async { [weak self] in
            guard let self = self else { return }
            if self.session.inputs.isEmpty {
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                      let input = try? AVCaptureDeviceInput(device: device), self.session.canAddInput(input) else {
                    DispatchQueue.main.async {
                        self.caption.text = "Камера недоступна. Можно выбрать фото."
                        self.cameraButton.isEnabled = true
                    }
                    return
                }
                self.session.addInput(input)
            }
            if !self.session.isRunning { self.session.startRunning() }
            let running = self.session.isRunning
            DispatchQueue.main.async {
                if running && self.preview == nil {
                    let layer = AVCaptureVideoPreviewLayer(session: self.session)
                    layer.videoGravity = .resizeAspectFill
                    layer.connection?.videoOrientation = .portrait
                    layer.frame = self.cameraBox.bounds
                    self.cameraBox.layer.addSublayer(layer)
                    self.preview = layer
                }
                self.cameraReady = running
                self.cameraButton.isEnabled = !running
                self.caption.text = running ? "Камера готова." : "Камера не запустилась. Можно выбрать фото."
            }
        }
    }

    @objc private func pickPhoto() {
        var config = PHPickerConfiguration()
        config.selectionLimit = 1
        config.filter = .images
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else { return }
        let request = UUID()
        photoRequest = request
        caption.text = "Загружаю фото…"
        provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
            let image = object as? UIImage
            DispatchQueue.main.async {
                guard let self = self, request == self.photoRequest else { return }
                guard let image = image else {
                    self.caption.text = "Фото не открылось. Выбери другое."
                    return
                }
                self.photo.image = image
                self.photo.layer.removeAllAnimations()
                self.photo.transform = .identity
                self.photo.alpha = 1
                self.hint.isHidden = true
                self.throwButton.isEnabled = true
                self.caption.text = "Фото готово. Нажми «Бросить в AR»."
            }
        }
    }

    @objc private func throwPhoto() {
        guard photo.image != nil else { return }
        if UIAccessibility.isReduceMotionEnabled {
            photo.transform = .identity
            photo.alpha = 1
        } else {
            photo.layer.removeAllAnimations()
            photo.transform = CGAffineTransform(translationX: 0, y: 32).scaledBy(x: 0.55, y: 0.55)
            photo.alpha = 0.25
            UIView.animate(withDuration: 0.68, delay: 0, usingSpringWithDamping: 0.67,
                           initialSpringVelocity: 0.5, options: [.beginFromCurrentState], animations: {
                self.photo.transform = .identity
                self.photo.alpha = 1
            })
        }
        caption.text = "Фото появилось поверх камеры."
    }

    @objc private func resetPhoto() {
        photoRequest = UUID()
        photo.layer.removeAllAnimations()
        photo.transform = .identity
        photo.alpha = 1
        photo.image = nil
        hint.isHidden = false
        throwButton.isEnabled = false
        caption.text = cameraReady ? "Камера готова. Выбери фото." : "Выбери фото или открой камеру."
    }
}
