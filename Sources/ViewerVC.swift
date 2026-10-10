import SwiftUI
import UIKit

// MARK: - SwiftUI wrapper

struct ViewerRepresentable: UIViewControllerRepresentable {
    let rows: [Row]
    let start: Int
    let onClose: () -> Void

    func makeUIViewController(context: Context) -> ViewerVC {
        let vc = ViewerVC()
        vc.rows = rows
        vc.index = start
        vc.onClose = onClose
        return vc
    }

    func updateUIViewController(_ vc: ViewerVC, context: Context) {}
}

// MARK: - One zoomable page

final class ImagePageVC: UIViewController, UIScrollViewDelegate {
    let row: Row
    let index: Int
    private let scroll = UIScrollView()
    private let iv = UIImageView()
    private var task: URLSessionDataTask?
    var onDoubleTap: (() -> Void)?

    var isZoomed: Bool { scroll.zoomScale > 1.01 }
    var currentImage: UIImage? { iv.image }

    init(row: Row, index: Int) {
        self.row = row
        self.index = index
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        scroll.delegate = self
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 6
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        iv.contentMode = .scaleAspectFit
        scroll.addSubview(iv)
        view.addSubview(scroll)

        let dt = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        dt.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(dt)

        if let t = API.url("/thumb", ["p": row.p]) { iv.image = ImageLoader.shared.cached(t) }
        if let u = API.url("/img", ["p": row.p]) {
            task = ImageLoader.shared.load(u) { [weak self] img in
                if let img = img { self?.iv.image = img }
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if scroll.zoomScale == 1 {
            scroll.frame = view.bounds
            iv.frame = scroll.bounds
            scroll.contentSize = scroll.bounds.size
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { iv }

    @objc private func doubleTapped() { onDoubleTap?() }

    deinit { task?.cancel() }
}

// MARK: - Pager with gestures

final class ViewerVC: UIViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate,
                      UIGestureRecognizerDelegate {
    var rows: [Row] = []
    var index = 0
    var onClose: (() -> Void)?

    private let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal,
                                             options: [.interPageSpacing: 12])
    private let nameLabel = UILabel()
    private let toastLabel = UILabel()
    private var closing = false

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        pager.dataSource = self
        pager.delegate = self
        addChild(pager)
        pager.view.frame = view.bounds
        pager.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(pager.view)
        pager.didMove(toParent: self)
        if let first = page(index) { pager.setViewControllers([first], direction: .forward, animated: false) }

        nameLabel.textColor = .white
        nameLabel.font = .systemFont(ofSize: 12, weight: .medium)
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(nameLabel)

        let close = makeButton("xmark.circle.fill")
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        let more = makeButton("ellipsis.circle.fill")
        more.showsMenuAsPrimaryAction = true
        more.menu = buildMenu()

        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            close.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 12),
            close.topAnchor.constraint(equalTo: g.topAnchor, constant: 8),
            more.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12),
            more.topAnchor.constraint(equalTo: g.topAnchor, constant: 8),
            nameLabel.leadingAnchor.constraint(equalTo: close.trailingAnchor, constant: 8),
            nameLabel.trailingAnchor.constraint(equalTo: more.leadingAnchor, constant: -8),
            nameLabel.centerYAnchor.constraint(equalTo: close.centerYAnchor),
        ])

        toastLabel.textColor = .white
        toastLabel.backgroundColor = UIColor(white: 0.1, alpha: 0.92)
        toastLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        toastLabel.textAlignment = .center
        toastLabel.numberOfLines = 2
        toastLabel.layer.cornerRadius = 12
        toastLabel.clipsToBounds = true
        toastLabel.alpha = 0
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(toastLabel)
        NSLayoutConstraint.activate([
            toastLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toastLabel.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -24),
            toastLabel.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48),
            toastLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
        ])

        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.delegate = self
        view.addGestureRecognizer(pan)

        updateLabel()
    }

    // MARK: helpers

    private func makeButton(_ symbol: String) -> UIButton {
        let b = UIButton(type: .system)
        let cfg = UIImage.SymbolConfiguration(pointSize: 28, weight: .regular)
        b.setImage(UIImage(systemName: symbol, withConfiguration: cfg), for: .normal)
        b.tintColor = UIColor(white: 1, alpha: 0.85)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 40).isActive = true
        b.heightAnchor.constraint(equalToConstant: 40).isActive = true
        view.addSubview(b)
        return b
    }

    private var currentPage: ImagePageVC? { pager.viewControllers?.first as? ImagePageVC }
    private var currentRow: Row? { currentPage?.row ?? (index < rows.count ? rows[index] : nil) }

    private func page(_ i: Int) -> ImagePageVC? {
        guard i >= 0, i < rows.count else { return nil }
        let p = ImagePageVC(row: rows[i], index: i)
        p.onDoubleTap = { [weak self] in
            guard let self = self, let r = self.rows[safe: i] else { return }
            Clip.copy(r.n)
            self.toast("Copied filename")
        }
        return p
    }

    private func updateLabel() {
        nameLabel.text = currentRow?.n ?? ""
    }

    func toast(_ text: String) {
        toastLabel.text = "  " + text + "  "
        UIView.animate(withDuration: 0.15) { self.toastLabel.alpha = 1 }
        UIView.animate(withDuration: 0.3, delay: 1.8, options: []) { self.toastLabel.alpha = 0 }
    }

    private func buildMenu() -> UIMenu {
        let info = UIAction(title: "Prompt info", image: UIImage(systemName: "text.alignleft")) { [weak self] _ in self?.showPrompt() }
        let share = UIAction(title: "Share image", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in self?.shareImage() }
        let name = UIAction(title: "Copy filename", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
            if let r = self?.currentRow { Clip.copy(r.n); self?.toast("Copied filename") }
        }
        let path = UIAction(title: "Copy path", image: UIImage(systemName: "folder")) { [weak self] _ in
            if let r = self?.currentRow { Clip.copy(r.p); self?.toast("Copied path") }
        }
        let regen = UIAction(title: "Regen (full)", image: UIImage(systemName: "arrow.triangle.2.circlepath")) { [weak self] _ in
            self?.send("/regen_phone", ["mode": "full"], label: "Regen")
        }
        let i2i = UIAction(title: "Regen i2i", image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in
            self?.send("/regen_phone", ["mode": "i2i", "strength": "0.7"], label: "i2i")
        }
        let cref = UIAction(title: "Use as character ref", image: UIImage(systemName: "person.crop.square")) { [weak self] _ in
            self?.send("/cref_phone", ["mode": "character"], label: "Char ref")
        }
        let asChar = UIAction(title: "Regen as character...", image: UIImage(systemName: "person.2")) { [weak self] _ in
            self?.pickCharacter()
        }
        let withMix = UIAction(title: "Regen with mix...", image: UIImage(systemName: "paintpalette")) { [weak self] _ in
            self?.pickMix()
        }
        let gen = UIMenu(title: "Generate", options: .displayInline, children: [regen, asChar, withMix, i2i, cref])
        return UIMenu(children: [info, share, name, path, gen])
    }

    private func showPrompt() {
        guard let r = currentRow else { return }
        let host = UIHostingController(rootView: PromptSheet(row: r))
        host.modalPresentationStyle = .pageSheet
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        present(host, animated: true)
    }

    private func pickCharacter() {
        let host = UIHostingController(rootView: CharPickerSheet(onPick: { [weak self] name in
            self?.send("/regen_phone", ["mode": "full", "char": name], label: "Regen " + name)
        }))
        host.modalPresentationStyle = .pageSheet
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        present(host, animated: true)
    }

    private func pickMix() {
        let host = UIHostingController(rootView: MixPickerSheet(onPick: { [weak self] id in
            self?.send("/regen_phone", ["mode": "full", "mix_id": id], label: "Regen mix " + id)
        }))
        host.modalPresentationStyle = .pageSheet
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        present(host, animated: true)
    }

    private func shareImage() {
        guard let img = currentPage?.currentImage else { toast("Image not loaded yet"); return }
        let vc = UIActivityViewController(activityItems: [img], applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = view
        vc.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: 60, width: 1, height: 1)
        present(vc, animated: true)
    }

    private func send(_ path: String, _ query: [String: String], label: String) {
        guard let r = currentRow, let imgURL = API.url("/img", ["p": r.p]), let target = API.url(path, query) else {
            toast("Set the server address first")
            return
        }
        toast(label + ": sending...")
        Task { @MainActor in
            do {
                let (data, _) = try await URLSession.shared.data(from: imgURL)
                var req = URLRequest(url: target)
                req.httpMethod = "POST"
                req.httpBody = data
                req.timeoutInterval = 180
                let (resp, _) = try await URLSession.shared.data(for: req)
                var msg = String(data: resp, encoding: .utf8) ?? "done"
                if let obj = try? JSONSerialization.jsonObject(with: resp) as? [String: Any] {
                    if let ok = obj["ok"] as? Bool, ok { msg = "ok" }
                    else if let e = obj["error"] as? String { msg = e }
                }
                self.toast(label + ": " + String(msg.prefix(80)))
            } catch {
                self.toast(label + " failed: " + error.localizedDescription)
            }
        }
    }

    // MARK: pager data source

    func pageViewController(_ pageViewController: UIPageViewController,
                            viewControllerBefore viewController: UIViewController) -> UIViewController? {
        guard let p = viewController as? ImagePageVC else { return nil }
        return page(p.index - 1)
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            viewControllerAfter viewController: UIViewController) -> UIViewController? {
        guard let p = viewController as? ImagePageVC else { return nil }
        return page(p.index + 1)
    }

    func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        if completed, let cur = currentPage {
            index = cur.index
            updateLabel()
        }
    }

    // MARK: gestures

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let pan = g as? UIPanGestureRecognizer else { return true }
        if currentPage?.isZoomed == true { return false }
        let v = pan.velocity(in: view)
        return abs(v.y) > abs(v.x) * 1.3
    }

    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        guard !closing else { return }
        let t = g.translation(in: view)
        switch g.state {
        case .changed:
            view.transform = CGAffineTransform(translationX: 0, y: t.y)
            view.alpha = max(0.35, 1 - abs(t.y) / 700)
        case .ended, .cancelled:
            let v = g.velocity(in: view)
            if t.y > 120 || v.y > 1000 {
                closing = true
                UIView.animate(withDuration: 0.2, animations: {
                    self.view.transform = CGAffineTransform(translationX: 0, y: self.view.bounds.height)
                    self.view.alpha = 0
                }, completion: { _ in self.onClose?() })
            } else {
                let up = (t.y < -90 || v.y < -1000)
                UIView.animate(withDuration: 0.2) {
                    self.view.transform = .identity
                    self.view.alpha = 1
                }
                if up { showPrompt() }
            }
        default:
            break
        }
    }

    @objc private func closeTapped() { onClose?() }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
