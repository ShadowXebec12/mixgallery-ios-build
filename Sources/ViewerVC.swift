import SwiftUI
import UIKit

// MARK: - SwiftUI wrapper

struct ViewerRepresentable: UIViewControllerRepresentable {
    let rows: [Row]
    let start: Int
    var isV3: Bool = false
    var autoplay: Bool = false
    let onClose: () -> Void

    func makeUIViewController(context: Context) -> ViewerVC {
        let vc = ViewerVC()
        vc.rows = rows
        vc.index = min(max(start, 0), max(rows.count - 1, 0))
        vc.isV3 = isV3
        vc.autoplay = autoplay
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

// MARK: - Filmstrip cell

final class FilmCell: UICollectionViewCell {
    private let iv = UIImageView()
    private var task: URLSessionDataTask?
    private var key = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = UIColor(white: 0.15, alpha: 1)
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.frame = contentView.bounds
        iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(iv)
        contentView.layer.borderColor = UIColor.white.cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        task?.cancel()
        task = nil
        key = ""
        iv.image = nil
        contentView.layer.borderWidth = 0
    }

    func configure(url: URL?, current: Bool) {
        contentView.layer.borderWidth = current ? 2 : 0
        alpha = current ? 1 : 0.65
        guard let url = url else { return }
        key = url.absoluteString
        if let hit = ImageLoader.shared.cached(url) { iv.image = hit; return }
        let myKey = key
        task = ImageLoader.shared.load(url) { [weak self] img in
            guard let self = self, self.key == myKey else { return }
            self.iv.image = img
        }
    }
}

// MARK: - Pager with gestures, filmstrip, ratings and slideshow

final class ViewerVC: UIViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate,
                      UIGestureRecognizerDelegate, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var rows: [Row] = []
    var index = 0
    var isV3 = false
    var autoplay = false
    var onClose: (() -> Void)?

    private let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal,
                                             options: [.interPageSpacing: 12])
    private let nameLabel = UILabel()
    private let toastLabel = UILabel()
    private let starStack = UIStackView()
    private var starButtons: [UIButton] = []
    private var favButton: UIButton!
    private var playButton: UIButton!
    private var moreButton: UIButton!
    private var film: UICollectionView!
    private var timer: Timer?
    private var playing = false
    private var closing = false

    override var prefersStatusBarHidden: Bool { true }

    private var slideSecs: Double {
        let v = UserDefaults.standard.double(forKey: "slideshowSecs")
        return v > 0 ? v : 3
    }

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

        // top bar
        nameLabel.textColor = .white
        nameLabel.font = .systemFont(ofSize: 12, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(nameLabel)

        let close = makeButton("xmark.circle.fill")
        close.accessibilityIdentifier = "viewer-close"
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        playButton = makeButton("play.circle.fill")
        playButton.accessibilityIdentifier = "viewer-play"
        playButton.addTarget(self, action: #selector(playTapped), for: .touchUpInside)
        favButton = makeButton("heart")
        favButton.accessibilityIdentifier = "viewer-fav"
        favButton.addTarget(self, action: #selector(favTapped), for: .touchUpInside)
        moreButton = makeButton("ellipsis.circle.fill")
        moreButton.accessibilityIdentifier = "viewer-more"
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.menu = buildMenu()

        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            close.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 8),
            close.topAnchor.constraint(equalTo: g.topAnchor, constant: 6),
            moreButton.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -8),
            moreButton.topAnchor.constraint(equalTo: g.topAnchor, constant: 6),
            favButton.trailingAnchor.constraint(equalTo: moreButton.leadingAnchor, constant: -2),
            favButton.topAnchor.constraint(equalTo: g.topAnchor, constant: 6),
            playButton.trailingAnchor.constraint(equalTo: favButton.leadingAnchor, constant: -2),
            playButton.topAnchor.constraint(equalTo: g.topAnchor, constant: 6),
            nameLabel.leadingAnchor.constraint(equalTo: close.trailingAnchor, constant: 6),
            nameLabel.trailingAnchor.constraint(equalTo: playButton.leadingAnchor, constant: -6),
            nameLabel.centerYAnchor.constraint(equalTo: close.centerYAnchor),
        ])

        // filmstrip
        let fl = UICollectionViewFlowLayout()
        fl.scrollDirection = .horizontal
        fl.minimumLineSpacing = 4
        fl.sectionInset = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        film = UICollectionView(frame: .zero, collectionViewLayout: fl)
        film.backgroundColor = UIColor(white: 0, alpha: 0.55)
        film.showsHorizontalScrollIndicator = false
        film.dataSource = self
        film.delegate = self
        film.register(FilmCell.self, forCellWithReuseIdentifier: "f")
        film.accessibilityIdentifier = "viewer-filmstrip"
        film.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(film)
        NSLayoutConstraint.activate([
            film.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            film.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            film.bottomAnchor.constraint(equalTo: g.bottomAnchor),
            film.heightAnchor.constraint(equalToConstant: 72),
        ])

        // rating stars
        starStack.axis = .horizontal
        starStack.spacing = 4
        starStack.translatesAutoresizingMaskIntoConstraints = false
        for n in 1...5 {
            let b = UIButton(type: .system)
            b.tag = n
            b.tintColor = .systemYellow
            b.accessibilityIdentifier = "viewer-star-\(n)"
            b.setImage(UIImage(systemName: "star"), for: .normal)
            b.addTarget(self, action: #selector(starTapped(_:)), for: .touchUpInside)
            b.widthAnchor.constraint(equalToConstant: 40).isActive = true
            b.heightAnchor.constraint(equalToConstant: 36).isActive = true
            starButtons.append(b)
            starStack.addArrangedSubview(b)
        }
        view.addSubview(starStack)
        NSLayoutConstraint.activate([
            starStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            starStack.bottomAnchor.constraint(equalTo: film.topAnchor, constant: -4),
        ])

        // toast
        toastLabel.textColor = .white
        toastLabel.backgroundColor = UIColor(white: 0.1, alpha: 0.92)
        toastLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        toastLabel.textAlignment = .center
        toastLabel.numberOfLines = 2
        toastLabel.layer.cornerRadius = 12
        toastLabel.clipsToBounds = true
        toastLabel.alpha = 0
        toastLabel.accessibilityIdentifier = "viewer-toast"
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(toastLabel)
        NSLayoutConstraint.activate([
            toastLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toastLabel.bottomAnchor.constraint(equalTo: starStack.topAnchor, constant: -10),
            toastLabel.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48),
            toastLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
        ])

        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.delegate = self
        view.addGestureRecognizer(pan)

        updateChrome()
        Task { @MainActor in
            await RatingsStore.shared.refresh()
            self.updateChrome()
        }
        if autoplay { setPlaying(true) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        scrollFilm(animated: false)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setPlaying(false)
    }

    deinit {
        timer?.invalidate()
    }

    // MARK: helpers

    private func makeButton(_ symbol: String) -> UIButton {
        let b = UIButton(type: .system)
        let cfg = UIImage.SymbolConfiguration(pointSize: 26, weight: .regular)
        b.setImage(UIImage(systemName: symbol, withConfiguration: cfg), for: .normal)
        b.tintColor = UIColor(white: 1, alpha: 0.88)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 40).isActive = true
        b.heightAnchor.constraint(equalToConstant: 40).isActive = true
        view.addSubview(b)
        return b
    }

    private var currentPage: ImagePageVC? { pager.viewControllers?.first as? ImagePageVC }
    private var currentRow: Row? { index >= 0 && index < rows.count ? rows[index] : nil }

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

    func toast(_ text: String) {
        toastLabel.text = "  " + text + "  "
        UIView.animate(withDuration: 0.15) { self.toastLabel.alpha = 1 }
        UIView.animate(withDuration: 0.3, delay: 1.8, options: []) { self.toastLabel.alpha = 0 }
    }

    /// Refresh name, stars, heart and filmstrip highlight for the current image.
    private func updateChrome() {
        guard let r = currentRow else { return }
        nameLabel.text = r.n
        let cur = RatingsStore.shared.star(r.p, fallback: r.stars)
        for b in starButtons {
            b.setImage(UIImage(systemName: b.tag <= cur ? "star.fill" : "star"), for: .normal)
            b.accessibilityValue = b.tag <= cur ? "on" : "off"
        }
        let fav = RatingsStore.shared.isFav(r.p, v3: isV3)
        let cfg = UIImage.SymbolConfiguration(pointSize: 26, weight: .regular)
        favButton.setImage(UIImage(systemName: fav ? "heart.fill" : "heart", withConfiguration: cfg), for: .normal)
        favButton.tintColor = fav ? .systemPink : UIColor(white: 1, alpha: 0.88)
        favButton.accessibilityValue = fav ? "on" : "off"
        film?.reloadData()
        scrollFilm(animated: true)
    }

    private func scrollFilm(animated: Bool) {
        guard film != nil, index >= 0, index < rows.count else { return }
        film.scrollToItem(at: IndexPath(item: index, section: 0), at: .centeredHorizontally, animated: animated)
    }

    func goTo(_ i: Int, animated: Bool) {
        guard i != index || currentPage == nil, let p = page(i) else { return }
        let dir: UIPageViewController.NavigationDirection = i >= index ? .forward : .reverse
        index = i
        pager.setViewControllers([p], direction: dir, animated: animated, completion: nil)
        updateChrome()
    }

    // MARK: slideshow

    private func setPlaying(_ on: Bool) {
        playing = on
        timer?.invalidate()
        timer = nil
        UIApplication.shared.isIdleTimerDisabled = on
        let cfg = UIImage.SymbolConfiguration(pointSize: 26, weight: .regular)
        playButton?.setImage(UIImage(systemName: on ? "pause.circle.fill" : "play.circle.fill", withConfiguration: cfg),
                             for: .normal)
        if on && rows.count > 1 {
            timer = Timer.scheduledTimer(withTimeInterval: slideSecs, repeats: true) { [weak self] _ in
                guard let self = self, self.rows.count > 1 else { return }
                self.goTo((self.index + 1) % self.rows.count, animated: true)
            }
        }
    }

    @objc private func playTapped() {
        setPlaying(!playing)
        toast(playing ? "Slideshow \(Int(slideSecs)) s" : "Slideshow stopped")
    }

    // MARK: rating and favorite

    @objc private func starTapped(_ b: UIButton) {
        guard let r = currentRow else { return }
        let cur = RatingsStore.shared.star(r.p, fallback: r.stars)
        let value = (b.tag == cur) ? 0 : b.tag
        RatingsStore.shared.setStar(r.p, value)
        updateChrome()
        Task { @MainActor in
            do {
                try await API.postJSON("/rate", ["path": r.p, "value": value])
                self.toast(value == 0 ? "Rating cleared" : "Rated \(value) of 5")
            } catch {
                self.toast("Rate failed: " + error.localizedDescription)
            }
        }
    }

    @objc private func favTapped() {
        guard let r = currentRow else { return }
        let now = !RatingsStore.shared.isFav(r.p, v3: isV3)
        RatingsStore.shared.setFav(r.p, v3: isV3, on: now)
        updateChrome()
        Task { @MainActor in
            do {
                try await API.postJSON("/fav", ["kind": self.isV3 ? "images_v3" : "images", "key": r.p, "on": now])
                self.toast(now ? "Favorited" : "Unfavorited")
            } catch {
                self.toast("Fav failed: " + error.localizedDescription)
            }
        }
    }

    // MARK: menu

    private func buildMenu() -> UIMenu {
        let info = UIAction(title: "Prompt info", image: UIImage(systemName: "text.alignleft")) { [weak self] _ in self?.showPrompt() }
        let share = UIAction(title: "Share image", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in self?.shareImage() }
        let name = UIAction(title: "Copy filename", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
            if let r = self?.currentRow { Clip.copy(r.n); self?.toast("Copied filename") }
        }
        let path = UIAction(title: "Copy path", image: UIImage(systemName: "folder")) { [weak self] _ in
            if let r = self?.currentRow { Clip.copy(r.p); self?.toast("Copied path") }
        }
        let speeds: [Double] = [1, 2, 3, 5, 10, 20, 30]
        let speedMenu = UIMenu(title: "Slideshow speed", image: UIImage(systemName: "timer"),
                               children: speeds.map { s in
            UIAction(title: "\(Int(s)) s", state: abs(s - self.slideSecs) < 0.01 ? .on : .off) { [weak self] _ in
                UserDefaults.standard.set(s, forKey: "slideshowSecs")
                if self?.playing == true { self?.setPlaying(true) }
                self?.moreButton.menu = self?.buildMenu()
                self?.toast("Slideshow \(Int(s)) s")
            }
        })
        let regen = UIAction(title: "Regen (full)", image: UIImage(systemName: "arrow.triangle.2.circlepath")) { [weak self] _ in
            self?.send("/regen_phone", ["mode": "full"], label: "Regen")
        }
        let asChar = UIAction(title: "Regen as character...", image: UIImage(systemName: "person.2")) { [weak self] _ in
            self?.pickCharacter()
        }
        let withMix = UIAction(title: "Regen with mix...", image: UIImage(systemName: "paintpalette")) { [weak self] _ in
            self?.pickMix()
        }
        let i2i = UIAction(title: "Regen i2i", image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in
            self?.send("/regen_phone", ["mode": "i2i", "strength": "0.7"], label: "i2i")
        }
        let cref = UIAction(title: "Use as character ref", image: UIImage(systemName: "person.crop.square")) { [weak self] _ in
            self?.send("/cref_phone", ["mode": "character"], label: "Char ref")
        }
        let gen = UIMenu(title: "Generate", options: .displayInline, children: [regen, asChar, withMix, i2i, cref])
        return UIMenu(children: [info, share, name, path, speedMenu, gen])
    }

    private func presentSheet(_ host: UIViewController, large: Bool) {
        host.modalPresentationStyle = .pageSheet
        if let sheet = host.sheetPresentationController {
            sheet.detents = large ? [.large()] : [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        present(host, animated: true)
    }

    private func showPrompt() {
        guard let r = currentRow else { return }
        presentSheet(UIHostingController(rootView: PromptSheet(row: r, v3: isV3)), large: false)
    }

    private func pickCharacter() {
        presentSheet(UIHostingController(rootView: CharPickerSheet(onPick: { [weak self] name in
            self?.send("/regen_phone", ["mode": "full", "char": name], label: "Regen " + name)
        })), large: true)
    }

    private func pickMix() {
        presentSheet(UIHostingController(rootView: MixPickerSheet(onPick: { [weak self] id in
            self?.send("/regen_phone", ["mode": "full", "mix_id": id], label: "Regen mix " + id)
        })), large: true)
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

    // MARK: pager data source / delegate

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

    func pageViewController(_ pageViewController: UIPageViewController,
                            willTransitionTo pendingViewControllers: [UIViewController]) {
        if playing { setPlaying(false) }   // the user took over
    }

    func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        if completed, let cur = currentPage {
            index = cur.index
            updateChrome()
        }
    }

    // MARK: filmstrip data source

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { rows.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "f", for: indexPath) as! FilmCell
        cell.configure(url: API.url("/thumb", ["p": rows[indexPath.item].p]), current: indexPath.item == index)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        CGSize(width: 48, height: 64)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if playing { setPlaying(false) }
        goTo(indexPath.item, animated: true)
    }

    // MARK: gestures

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let pan = g as? UIPanGestureRecognizer else { return true }
        if currentPage?.isZoomed == true { return false }
        let v = pan.velocity(in: view)
        // do not steal horizontal scrubbing of the filmstrip
        let loc = pan.location(in: view)
        if film != nil, film.frame.contains(loc) { return false }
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
                setPlaying(false)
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

    @objc private func closeTapped() {
        setPlaying(false)
        onClose?()
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
