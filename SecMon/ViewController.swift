import UIKit
import AVFoundation
import CoreMedia

final class ViewController: UIViewController {

    // MARK: - UI

    private let videoContainerView = UIView()
    private let displayLayer = AVSampleBufferDisplayLayer()

    /// Always on top of video.
    private let overlayView = UIView()
    private let hudBar = UIView()
    private let titleLabel = UILabel()
    private let connectionBadge = UILabel()
    private let fpsLabel = UILabel()
    private let statusLabel = UILabel()
    private let welcomeBanner = UILabel()

    // MARK: - State

    private var receiver: VideoReceiver?
    private var frameCount = 0
    private var fpsTimer: CADisplayLink?
    private var isConnected = false
    private var hasReceivedFrame = false

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        AppLog.info("viewDidLoad", category: .ui)
        setupOverlay()
        setupVideoContainer()
        startFpsTimer()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        AppLog.info("viewWillAppear bounds=\(view.bounds)", category: .ui)
        view.bringSubviewToFront(overlayView)
        statusLabel.isHidden = false
        hudBar.isHidden = false
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if receiver == nil {
            startReceiver()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        displayLayer.frame = videoContainerView.bounds
        view.bringSubviewToFront(overlayView)
    }

    // MARK: - Setup

    private func setupVideoContainer() {
        view.backgroundColor = .black

        videoContainerView.backgroundColor = .black
        videoContainerView.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(videoContainerView, at: 0)
        NSLayoutConstraint.activate([
            videoContainerView.topAnchor.constraint(equalTo: view.topAnchor),
            videoContainerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            videoContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            videoContainerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
        displayLayer.frame = videoContainerView.bounds
        videoContainerView.layer.addSublayer(displayLayer)
        AppLog.info("Display layer configured (no timebase — iOS 12 safe)", category: .ui)
    }

    private func setupOverlay() {
        overlayView.translatesAutoresizingMaskIntoConstraints = false
        overlayView.backgroundColor = .clear
        overlayView.isUserInteractionEnabled = false
        view.addSubview(overlayView)
        NSLayoutConstraint.activate([
            overlayView.topAnchor.constraint(equalTo: view.topAnchor),
            overlayView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            overlayView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            overlayView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        hudBar.backgroundColor = UIColor(white: 0, alpha: 0.72)
        hudBar.translatesAutoresizingMaskIntoConstraints = false
        overlayView.addSubview(hudBar)

        titleLabel.text = "SecMon"
        titleLabel.textColor = .white
        titleLabel.font = .systemFont(ofSize: 15, weight: .bold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        hudBar.addSubview(titleLabel)

        connectionBadge.text = "● …"
        connectionBadge.textColor = UIColor(white: 0.85, alpha: 1)
        connectionBadge.font = .systemFont(ofSize: 13, weight: .medium)
        connectionBadge.translatesAutoresizingMaskIntoConstraints = false
        hudBar.addSubview(connectionBadge)

        fpsLabel.text = "FPS: —"
        fpsLabel.textColor = UIColor(red: 0.4, green: 1.0, blue: 0.5, alpha: 1)
        if #available(iOS 13.0, *) {
            fpsLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        } else {
            fpsLabel.font = UIFont(name: "Menlo-Regular", size: 14) ?? .systemFont(ofSize: 14, weight: .semibold)
        }
        fpsLabel.translatesAutoresizingMaskIntoConstraints = false
        hudBar.addSubview(fpsLabel)

        statusLabel.text = "Подключение к Mac…\n\(NetworkEndpoints.host):\(NetworkEndpoints.videoPort)"
        statusLabel.textColor = .yellow
        statusLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.backgroundColor = UIColor(white: 0.1, alpha: 0.85)
        statusLabel.layer.cornerRadius = 10
        statusLabel.layer.masksToBounds = true
        statusLabel.layer.borderWidth = 1
        statusLabel.layer.borderColor = UIColor.yellow.withAlphaComponent(0.5).cgColor
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        // iOS 12: explicit padding via height from content
        statusLabel.setContentHuggingPriority(.required, for: .vertical)
        overlayView.addSubview(statusLabel)

        welcomeBanner.text = ""
        welcomeBanner.textColor = .white
        welcomeBanner.font = .systemFont(ofSize: 18, weight: .bold)
        welcomeBanner.textAlignment = .center
        welcomeBanner.numberOfLines = 0
        welcomeBanner.backgroundColor = UIColor(red: 0.1, green: 0.55, blue: 0.2, alpha: 0.92)
        welcomeBanner.layer.cornerRadius = 12
        welcomeBanner.layer.masksToBounds = true
        welcomeBanner.alpha = 0
        welcomeBanner.isHidden = true
        welcomeBanner.translatesAutoresizingMaskIntoConstraints = false
        overlayView.addSubview(welcomeBanner)

        NSLayoutConstraint.activate([
            hudBar.topAnchor.constraint(equalTo: overlayView.topAnchor),
            hudBar.leadingAnchor.constraint(equalTo: overlayView.leadingAnchor),
            hudBar.trailingAnchor.constraint(equalTo: overlayView.trailingAnchor),
            hudBar.heightAnchor.constraint(equalToConstant: 36),

            titleLabel.leadingAnchor.constraint(equalTo: hudBar.leadingAnchor, constant: 12),
            titleLabel.centerYAnchor.constraint(equalTo: hudBar.centerYAnchor),

            connectionBadge.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 16),
            connectionBadge.centerYAnchor.constraint(equalTo: hudBar.centerYAnchor),

            fpsLabel.trailingAnchor.constraint(equalTo: hudBar.trailingAnchor, constant: -12),
            fpsLabel.centerYAnchor.constraint(equalTo: hudBar.centerYAnchor),

            statusLabel.centerXAnchor.constraint(equalTo: overlayView.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: overlayView.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: overlayView.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: overlayView.trailingAnchor, constant: -24),
            statusLabel.widthAnchor.constraint(lessThanOrEqualTo: overlayView.widthAnchor, multiplier: 0.85),

            welcomeBanner.centerXAnchor.constraint(equalTo: overlayView.centerXAnchor),
            welcomeBanner.topAnchor.constraint(equalTo: hudBar.bottomAnchor, constant: 20),
            welcomeBanner.leadingAnchor.constraint(greaterThanOrEqualTo: overlayView.leadingAnchor, constant: 24),
            welcomeBanner.trailingAnchor.constraint(lessThanOrEqualTo: overlayView.trailingAnchor, constant: -24),
        ])

        updateConnectionBadge(connected: false, streaming: false)
    }

    private func startReceiver() {
        AppLog.info("Starting VideoReceiver", category: .ui)
        receiver = VideoReceiver(
            onFrame:  { [weak self] sb in self?.didReceiveFrame(sb) },
            onStatus: { [weak self] text in
                AppLog.info("Status: \(text)", category: .network)
                DispatchQueue.main.async { self?.handleStatus(text) }
            }
        )
        receiver?.connect()
    }

    private func startFpsTimer() {
        fpsTimer = CADisplayLink(target: self, selector: #selector(fpsTimerFired))
        fpsTimer?.preferredFramesPerSecond = 1
        fpsTimer?.add(to: .main, forMode: .common)
    }

    @objc private func fpsTimerFired() {
        if frameCount > 0 {
            fpsLabel.text = "FPS: \(frameCount)"
        } else if isConnected {
            fpsLabel.text = "FPS: 0"
        } else {
            fpsLabel.text = "FPS: —"
        }
        frameCount = 0
    }

    // MARK: - Status

    private func handleStatus(_ text: String) {
        if text.contains("Connected") {
            isConnected = true
            updateConnectionBadge(connected: true, streaming: hasReceivedFrame)
            showWelcome()
            statusLabel.isHidden = true
            return
        }

        isConnected = false
        hasReceivedFrame = false
        updateConnectionBadge(connected: false, streaming: false)
        welcomeBanner.isHidden = true
        welcomeBanner.alpha = 0
        statusLabel.isHidden = false
        statusLabel.text = text
    }

    private func showWelcome() {
        welcomeBanner.text = "SecMon подключён к Mac ✓\n\(NetworkEndpoints.host):\(NetworkEndpoints.videoPort)"
        welcomeBanner.isHidden = false
        UIView.animate(withDuration: 0.35) {
            self.welcomeBanner.alpha = 1
        }
    }

    private func updateConnectionBadge(connected: Bool, streaming: Bool) {
        if streaming {
            connectionBadge.text = "● LIVE"
            connectionBadge.textColor = UIColor(red: 0.3, green: 1, blue: 0.4, alpha: 1)
        } else if connected {
            connectionBadge.text = "● ONLINE"
            connectionBadge.textColor = UIColor(red: 0.4, green: 0.85, blue: 1, alpha: 1)
        } else {
            connectionBadge.text = "● OFFLINE"
            connectionBadge.textColor = UIColor(red: 1, green: 0.45, blue: 0.4, alpha: 1)
        }
    }

    // MARK: - Frame handling

    private func didReceiveFrame(_ sb: CMSampleBuffer) {
        if displayLayer.status == .failed {
            if let err = displayLayer.error {
                AppLog.error("Display layer failed: \(err.localizedDescription)", category: .ui)
            } else {
                AppLog.error("Display layer failed with unknown error", category: .ui)
            }
            displayLayer.flush()
        }

        AppLog.info("[ENQUEUE] status=\(displayLayer.status.rawValue)", category: .ui)
        SecMonSafeEnqueue(displayLayer, sb) { message in
            AppLog.error("[ENQUEUE] exception: \(message)", category: .ui)
        }

        if displayLayer.status == .failed {
            if let err = displayLayer.error {
                AppLog.error("Display layer failed after enqueue: \(err.localizedDescription)", category: .ui)
            }
        }

        if !hasReceivedFrame {
            hasReceivedFrame = true
            updateConnectionBadge(connected: true, streaming: true)
            UIView.animate(withDuration: 0.4, delay: 2.0, options: [], animations: {
                self.welcomeBanner.alpha = 0
            }, completion: { _ in
                self.welcomeBanner.isHidden = true
            })
        }
        frameCount += 1
    }
}
