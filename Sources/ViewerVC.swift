import SwiftUI
import UIKit

// MARK: - SwiftUI wrapper

struct ViewerRepresentable: UIViewControllerRepresentable {
    let rows: [Row]
    let start: Int
    var isV3: Bool = false
    var autoplay: Bool = false
    var pose: String = ""
    var selected: Set<Int> = []
    var onSelectionChanged: (Set<Int>) -> Void = { _ in }
    let onClose: () -> Void

    func makeUIViewController(context: Context) -> ViewerVC {
        let vc = ViewerVC()
        vc.rows = rows
        vc.index = min(max(start, 0), max(rows.count - 1, 0))
        vc.isV3 = isV3
        vc.autoplay = autoplay
        vc.pose = pose
        vc.selected = selected
        vc.onSelectionChanged = onSelectionChanged
        vc.onClose = onClose
        return vc
    }

    func updateUIViewController(_ vc: ViewerVC, context: Context) {
        vc.onSelectionChanged = onSelectionChanged
        vc.onClose = onClose
    }
}

// MARK: - One zoomable page

final class ImagePageVC: UIViewController, UIScrollViewDelegate {
    let row: Row
    let index: Int
    private let scroll = UIScrollView()
    private let iv = UIImageView()
    private var task: URLSessionDataTask?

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

    func toggleZoom() {
        scroll.setZoomScale(isZoomed ? 1 : 2.5, animated: true)
    }

    deinit { task?.cancel() }
}

// MARK: - Filmstrip cell

final class FilmCell: UICollectionViewCell {
    private let iv = UIImageView()
    private let mark = UIView()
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
        mark.backgroundColor = .systemBlue
        mark.layer.cornerRadius = 5
        mark.frame = CGRect(x: contentView.bounds.width - 13, y: 3, width: 10, height: 10)
        mark.autoresizingMask = [.flexibleLeftMargin]
        mark.isHidden = true
        contentView.addSubview(mark)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        task?.cancel()
        task = nil
        key = ""
        iv.image = nil
        contentView.layer.borderWidth = 0
        mark.isHidden = true
    }

    func configure(url: URL?, current: Bool, selected: Bool) {
        contentView.layer.borderWidth = current ? 2 : 0
        alpha = current ? 1 : 0.65
        mark.isHidden = !selected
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

// MARK: - Pager with gestures, filmstrip, ratings, selection and slideshow

final class ViewerVC: UIViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate,
                      UIGestureRecognizerDelegate, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var rows: [Row] = []
    var index = 0
    var isV3 = false
    var autoplay = false
    var pose = ""
    var selected: Set<Int> = []
    var onSelectionChanged: ((Set<Int>) -> Void)?
    var onClose: (() -> Void)?

    private let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal,
                                             options: [.interPageSpacing: 12])
    private let nameLabel = UILabel()
    private let toastLabel = UILabel()
    private let selLabel = UILabel()
    private let starStack = UIStackView()
    private var starButtons: [UIButton] = []
    private var favButton: UIButton!
    private var playButton: UIButton!
    private var moreButton: UIButton!
    private var selectButton: UIButton!
    private var film: UICollectionView!
    private var timer: Timer?
    private var playing = false
    private var closing = false
    private var statusObserver: NSObjectProtocol?

    override var prefersStatusBarHidden: Bool { true }

    private var slideSecs: Double {
        let v = UserDefaults.standard.double(forKey: "slideshowSecs")
        return v > 0 ? v : 3
    }

    private let symCfg = UIImage.SymbolConfiguration(pointSize: 26, weight: .regular)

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
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.addSubview(nameLabel)

        let close = makeButton("xmark.circle.fill", "viewer-close")
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        selectButton = makeButton("checkmark.circle", "viewer-select")
        selectButton.addTarget(self, action: #selector(selectTapped), for: .touchUpInside)
        playButton = makeButton("play.circle.fill", "viewer-play")
        playButton.addTarget(self, action: #selector(playTapped), for: .touchUpInside)
        favButton = makeButton("heart", "viewer-fav")
        favButton.addTarget(self, action: #selector(favTapped), for: .touchUpInside)
        moreButton = makeButton("ellipsis.circle.fill", "viewer-more")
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
            selectButton.trailingAnchor.constraint(equalTo: playButton.leadingAnchor, constant: -2),
            selectButton.topAnchor.constraint(equalTo: g.topAnchor, constant: 6),
            nameLabel.leadingAnchor.constraint(equalTo: close.trailingAnchor, constant: 6),
            nameLabel.trailingAnchor.constraint(equalTo: selectButton.leadingAnchor, constant: -6),
            nameLabel.centerYAnchor.constraint(equalTo: close.centerYAnchor),
        ])

        // "N selected" pill
        selLabel.textColor = .white
        selLabel.backgroundColor = UIColor(red: 0, green: 0.4, blue: 0.8, alpha: 1)
        selLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        selLabel.textAlignment = .center
        selLabel.layer.cornerRadius = 12
        selLabel.clipsToBounds = true
        selLabel.isHidden = true
        selLabel.accessibilityIdentifier = "viewer-selcount"
        selLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(selLabel)
        NSLayoutConstraint.activate([
            selLabel.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 12),
            selLabel.topAnchor.constraint(equalTo: close.bottomAnchor, constant: 8),
            selLabel.heightAnchor.constraint(equalToConstant: 24),
            selLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 96),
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
        film.isHidden = !Prefs.showFilmstrip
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
        starStack.isHidden = !Prefs.showViewerStars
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
        let starBottom = Prefs.showFilmstrip
            ? starStack.bottomAnchor.constraint(equalTo: film.topAnchor, constant: -4)
            : starStack.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8)
        NSLayoutConstraint.activate([starStack.centerXAnchor.constraint(equalTo: view.centerXAnchor), starBottom])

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
            toastLabel.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -132),
            toastLabel.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48),
            toastLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
        ])

        installGestures()

        statusObserver = NotificationCenter.default.addObserver(forName: .genStatus, object: nil, queue: .main) { [weak self] n in
            if let t = n.userInfo?["text"] as? String { self?.toast(t) }
        }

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
        if let o = statusObserver { NotificationCenter.default.removeObserver(o) }
    }

    // MARK: helpers

    private func makeButton(_ symbol: String, _ id: String) -> UIButton {
        let b = UIButton(type: .system)
        b.setImage(UIImage(systemName: symbol, withConfiguration: symCfg), for: .normal)
        b.tintColor = UIColor(white: 1, alpha: 0.88)
        b.accessibilityIdentifier = id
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
        return ImagePageVC(row: rows[i], index: i)
    }

    func toast(_ text: String) {
        toastLabel.text = "  " + text + "  "
        UIView.animate(withDuration: 0.15) { self.toastLabel.alpha = 1 }
        UIView.animate(withDuration: 0.3, delay: 2.0, options: []) { self.toastLabel.alpha = 0 }
    }

    /// Refresh name, stars, heart, selection and filmstrip highlight for the current image.
    private func updateChrome() {
        guard let r = currentRow else { return }
        nameLabel.text = r.n
        let cur = RatingsStore.shared.star(r.p, fallback: r.stars)
        for b in starButtons {
            b.setImage(UIImage(systemName: b.tag <= cur ? "star.fill" : "star"), for: .normal)
            b.accessibilityValue = b.tag <= cur ? "on" : "off"
        }
        let fav = RatingsStore.shared.isFav(r.p, v3: isV3)
        favButton.setImage(UIImage(systemName: fav ? "heart.fill" : "heart", withConfiguration: symCfg), for: .normal)
        favButton.tintColor = fav ? .systemPink : UIColor(white: 1, alpha: 0.88)
        favButton.accessibilityValue = fav ? "on" : "off"
        let sel = selected.contains(index)
        selectButton.setImage(UIImage(systemName: sel ? "checkmark.circle.fill" : "checkmark.circle", withConfiguration: symCfg),
                              for: .normal)
        selectButton.tintColor = sel ? .systemBlue : UIColor(white: 1, alpha: 0.88)
        selectButton.accessibilityValue = sel ? "on" : "off"
        selLabel.isHidden = selected.isEmpty
        selLabel.text = "  \(selected.count) selected  "
        film?.reloadData()
        scrollFilm(animated: true)
    }

    private func scrollFilm(animated: Bool) {
        guard film != nil, !film.isHidden, index >= 0, index < rows.count else { return }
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
        playButton?.setImage(UIImage(systemName: on ? "pause.circle.fill" : "play.circle.fill", withConfiguration: symCfg),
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

    // MARK: selection, rating and favorite

    @objc private func selectTapped() { toggleSelect() }

    private func toggleSelect() {
        if selected.contains(index) { selected.remove(index) } else { selected.insert(index) }
        onSelectionChanged?(selected)
        updateChrome()
    }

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

    // MARK: actions (menu items and assignable gestures share these)

    func perform(_ a: GestureAction) {
        guard let r = currentRow else { return }
        switch a {
        case .none: break
        case .share: shareImage()
        case .regen: quickGen(.regen)
        case .regenActual: quickGen(.actual)
        case .i2i: quickGen(.i2i)
        case .genSheet: showGenSheet()
        case .favorite: favTapped()
        case .select: toggleSelect()
        case .copyName: Clip.copy(r.n); toast("Copied filename")
        case .registerCref: run("Char ref") { try await Chargen.registerCref(path: r.p) }
        case .registerVibe: run("Vibe") { try await Chargen.registerVibe(path: r.p) }
        case .queueJob: toast(JobQueue.shared.add(r.p) ? "Queued for job (\(JobQueue.shared.paths.count))" : "Already queued")
        case .promptInfo: showPrompt()
        case .labels: showLabels()
        case .zoom: currentPage?.toggleZoom()
        }
    }

    private func run(_ label: String, _ op: @escaping () async throws -> String) {
        toast(label + "...")
        Task { @MainActor in
            do { self.toast(try await op()) }
            catch { self.toast(label + " failed: " + error.localizedDescription) }
        }
    }

    private func quickGen(_ preset: GenOptions.Preset) {
        guard let r = currentRow else { return }
        if isV3 && !(preset == .regen || preset == .i2i) { toast("Not available for V3 images"); return }
        var o = GenOptions()
        o.preset = preset
        toast(preset.title + ": sending...")
        let pose = self.pose
        Task { @MainActor in
            self.toast(await GenService.send(rows: [r], pose: pose, opts: o))
        }
    }

    private func buildMenu() -> UIMenu {
        var elements: [UIMenuElement] = []
        for id in OrderList.viewerMenu.current {
            switch id {
            case "promptInfo":
                elements.append(UIAction(title: "Prompt info", image: UIImage(systemName: "text.alignleft")) { [weak self] _ in self?.showPrompt() })
            case "labels":
                elements.append(UIAction(title: "Labels and quick tags", image: UIImage(systemName: "tag")) { [weak self] _ in self?.showLabels() })
            case "poseList":
                elements.append(UIAction(title: "Add to pose list", image: UIImage(systemName: "list.bullet")) { [weak self] _ in self?.showPoseList() })
            case "share":
                elements.append(UIAction(title: "Share image", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in self?.shareImage() })
            case "save":
                elements.append(UIAction(title: "Save to Photos", image: UIImage(systemName: "square.and.arrow.down")) { [weak self] _ in
                    guard let r = self?.currentRow else { return }
                    self?.run("Save") { try await PhotoSaver.save(path: r.p); return "Saved to Photos" }
                })
            case "copyPC":
                elements.append(UIAction(title: "Copy image to PC", image: UIImage(systemName: "desktopcomputer")) { [weak self] _ in
                    guard let r = self?.currentRow else { return }
                    self?.run("Copy to PC") { try await API.postJSON("/copyimage", ["path": r.p]); return "Image copied on the PC" }
                })
            case "copy":
                let name = UIAction(title: "Filename") { [weak self] _ in self?.perform(.copyName) }
                let path = UIAction(title: "Path") { [weak self] _ in
                    if let r = self?.currentRow { Clip.copy(r.p); self?.toast("Copied path") }
                }
                let hash = UIAction(title: "Hash") { [weak self] _ in
                    if let r = self?.currentRow { Clip.copy(r.h ?? ""); self?.toast((r.h ?? "").isEmpty ? "No hash" : "Copied hash") }
                }
                elements.append(UIMenu(title: "Copy", image: UIImage(systemName: "doc.on.doc"), children: [name, path, hash]))
            case "cref":
                elements.append(UIAction(title: "Register as char ref", image: UIImage(systemName: "person.crop.square")) { [weak self] _ in self?.perform(.registerCref) })
            case "vibe":
                elements.append(UIAction(title: "Register as vibe", image: UIImage(systemName: "sparkles")) { [weak self] _ in self?.perform(.registerVibe) })
            case "queueJob":
                elements.append(UIAction(title: "Queue for job", image: UIImage(systemName: "tray.and.arrow.down")) { [weak self] _ in self?.perform(.queueJob) })
            case "slideshowSpeed":
                let speeds: [Double] = [1, 2, 3, 5, 10, 20, 30]
                let now = slideSecs
                elements.append(UIMenu(title: "Slideshow speed", image: UIImage(systemName: "timer"), children: speeds.map { s in
                    UIAction(title: "\(Int(s)) s", state: abs(s - now) < 0.01 ? .on : .off) { [weak self] _ in
                        UserDefaults.standard.set(s, forKey: "slideshowSecs")
                        if self?.playing == true { self?.setPlaying(true) }
                        self?.moreButton.menu = self?.buildMenu()
                        self?.toast("Slideshow \(Int(s)) s")
                    }
                }))
            default:
                break
            }
        }
        var gens: [UIMenuElement] = [
            UIAction(title: "Regen", image: UIImage(systemName: "arrow.triangle.2.circlepath")) { [weak self] _ in self?.quickGen(.regen) },
        ]
        if !isV3 {
            gens.append(UIAction(title: "Regen actual", image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in self?.quickGen(.actual) })
        }
        gens.append(UIAction(title: "i2i " + String(format: "%.2f", GenDefaults.i2iStrength), image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in self?.quickGen(.i2i) })
        gens.append(UIAction(title: "Generate with options...", image: UIImage(systemName: "slider.horizontal.3")) { [weak self] _ in self?.showGenSheet() })
        elements.append(UIMenu(title: "Generate", options: .displayInline, children: gens))
        return UIMenu(children: elements)
    }

    private func presentSheet(_ host: UIViewController, large: Bool) {
        if playing { setPlaying(false) }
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

    private func showLabels() {
        guard let r = currentRow else { return }
        presentSheet(UIHostingController(rootView: LabelsSheet(row: r, v3: isV3)), large: true)
    }

    private func showPoseList() {
        guard let r = currentRow else { return }
        presentSheet(UIHostingController(rootView: PoseListSheet(row: r)), large: true)
    }

    private func showGenSheet() {
        guard let r = currentRow else { return }
        let sheet = GenSheet(rows: [r], pose: pose, v3: isV3) { [weak self] msg in self?.toast(msg) }
        presentSheet(UIHostingController(rootView: sheet), large: true)
    }

    private func shareImage() {
        guard let img = currentPage?.currentImage else { toast("Image not loaded yet"); return }
        if playing { setPlaying(false) }
        let vc = UIActivityViewController(activityItems: [img], applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = view
        vc.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: 60, width: 1, height: 1)
        present(vc, animated: true)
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
        cell.configure(url: API.url("/thumb", ["p": rows[indexPath.item].p]),
                       current: indexPath.item == index,
                       selected: selected.contains(indexPath.item))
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

    // MARK: gestures (each one runs the action picked in Settings)

    private func installGestures() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.delegate = self
        view.addGestureRecognizer(pan)

        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        double.numberOfTapsRequired = 2
        double.delegate = self
        view.addGestureRecognizer(double)

        if ViewerGesture.tripleTap.action != .none {
            let triple = UITapGestureRecognizer(target: self, action: #selector(tripleTapped))
            triple.numberOfTapsRequired = 3
            triple.delegate = self
            view.addGestureRecognizer(triple)
            double.require(toFail: triple)
        }

        let two = UITapGestureRecognizer(target: self, action: #selector(twoFingerTapped))
        two.numberOfTouchesRequired = 2
        two.delegate = self
        view.addGestureRecognizer(two)

        let long = UILongPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
        long.minimumPressDuration = 0.45
        long.delegate = self
        view.addGestureRecognizer(long)
    }

    @objc private func doubleTapped() { perform(ViewerGesture.doubleTap.action) }
    @objc private func tripleTapped() { perform(ViewerGesture.tripleTap.action) }
    @objc private func twoFingerTapped() { perform(ViewerGesture.twoFingerTap.action) }
    @objc private func longPressed(_ g: UILongPressGestureRecognizer) {
        if g.state == .began { perform(ViewerGesture.longPress.action) }
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // never steal touches meant for the bar buttons, the stars or the filmstrip
        var v: UIView? = touch.view
        while let cur = v {
            if cur is UIControl || cur === film || cur === starStack { return false }
            v = cur.superview
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let pan = g as? UIPanGestureRecognizer else { return true }
        if currentPage?.isZoomed == true { return false }
        let v = pan.velocity(in: view)
        return abs(v.y) > abs(v.x) * 1.3
    }

    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // the pan may run alongside the pager; taps and long press should not double-fire with each other
        return g is UIPanGestureRecognizer || other is UIPanGestureRecognizer
    }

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
                if up { perform(ViewerGesture.swipeUp.action) }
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
