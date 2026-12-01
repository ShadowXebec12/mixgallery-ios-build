import SwiftUI
import UIKit

/// A chip tapped in the viewer: the grid behind it is filtered to this value.
indirect enum ViewerFilter {
    case mix(String)
    case char(String)
    case label(String)
    case prompt(String)   // fuzzy prompt id: open every image with the same prompt, grouped by album
    case everywhere(ViewerFilter)   // chip long press > Everywhere: every album, not just this view
}

// MARK: - SwiftUI wrapper

struct ViewerRepresentable: UIViewControllerRepresentable {
    let rows: [Row]
    let start: Int
    var isV3: Bool = false
    /// Unlabeled albums: show every label the file has (meta ones too), not the row's pose tags
    var allLabels: Bool = false
    var autoplay: Bool = false
    /// Opened.token: same token = the same open of the viewer being rebuilt, resume where it was.
    var session: UUID? = nil
    var pose: String = ""
    var selected: Set<Int> = []
    var onSelectionChanged: (Set<Int>) -> Void = { _ in }
    var onFilter: (ViewerFilter) -> Void = { _ in }
    let onClose: () -> Void
    /// The viewer is near the last loaded image: ask the grid for its next page (#78 filmstrip "Last image").
    var onNearEnd: (() -> Void)? = nil
    /// #84: the grid has more images after the ones handed to the viewer (not loaded yet)
    var moreAfter: Bool = false
    /// Called just before onClose with the image the viewer was on, so the grid can scroll to it.
    var onCloseAt: ((Int) -> Void)? = nil

    func makeUIViewController(context: Context) -> ViewerVC {
        let vc = ViewerVC()
        vc.rows = rows
        vc.index = min(max(start, 0), max(rows.count - 1, 0))
        if let t = session, let r = ViewerVC.resume, r.token == t,
           let i = rows.firstIndex(where: { $0.p == r.path }) {
            vc.index = i
        }
        vc.session = session
        vc.isV3 = isV3
        vc.allLabels = allLabels
        vc.autoplay = autoplay
        vc.pose = pose
        vc.selected = selected
        vc.onSelectionChanged = onSelectionChanged
        vc.onFilter = onFilter
        vc.onNearEnd = onNearEnd
        vc.moreAfter = moreAfter
        vc.onClose = { [weak vc] in
            if let vc = vc { onCloseAt?(vc.index) }
            onClose()
        }
        vc.onPeekGrid = { [weak vc] in if let vc = vc { onCloseAt?(vc.index) } }
        return vc
    }

    func updateUIViewController(_ vc: ViewerVC, context: Context) {
        vc.onSelectionChanged = onSelectionChanged
        vc.onFilter = onFilter
        vc.onNearEnd = onNearEnd
        vc.moreAfter = moreAfter
        vc.appendRows(rows)
        vc.onClose = { [weak vc] in
            if let vc = vc { onCloseAt?(vc.index) }
            onClose()
        }
        vc.onPeekGrid = { [weak vc] in if let vc = vc { onCloseAt?(vc.index) } }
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

    /// #106 double tap: zoom 2.5x onto the spot that was tapped (`p` in this page's view), again = back to fit.
    func toggleZoom(at p: CGPoint) {
        if isZoomed { scroll.setZoomScale(1, animated: true); return }
        let s: CGFloat = 2.5
        let pt = view.convert(p, to: iv)
        let w = scroll.bounds.width / s, h = scroll.bounds.height / s
        scroll.zoom(to: CGRect(x: pt.x - w / 2, y: pt.y - h / 2, width: w, height: h), animated: true)
    }

    deinit { task?.cancel() }
}

// MARK: - Filmstrip cell

final class FilmCell: UICollectionViewCell {
    private let iv = UIImageView()
    private let mark = UIView()
    private let stars = UILabel()
    private let colorBar = UIView()   // the grid's border color (label / similar prompt), #78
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
        colorBar.frame = CGRect(x: 0, y: contentView.bounds.height - 4, width: contentView.bounds.width, height: 4)
        colorBar.autoresizingMask = [.flexibleWidth, .flexibleTopMargin]
        colorBar.isHidden = true
        contentView.addSubview(colorBar)
        stars.font = .systemFont(ofSize: 9, weight: .bold)
        stars.textColor = .systemYellow
        stars.backgroundColor = UIColor(white: 0, alpha: 0.7)
        stars.textAlignment = .center
        stars.layer.cornerRadius = 6
        stars.clipsToBounds = true
        stars.frame = CGRect(x: 2, y: contentView.bounds.height - 18, width: 26, height: 12)
        stars.autoresizingMask = [.flexibleTopMargin]
        stars.isHidden = true
        contentView.addSubview(stars)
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
        stars.isHidden = true
        colorBar.isHidden = true
    }

    /// starCount > 0 shows a "★N" badge; color is the grid border color for this image (nil = none), #78.
    func configure(url: URL?, current: Bool, selected: Bool, starCount: Int = 0, color: UIColor? = nil) {
        contentView.layer.borderWidth = current ? 2 : 0
        alpha = current ? 1 : 0.65
        mark.isHidden = !selected
        stars.isHidden = starCount <= 0
        stars.text = "★\(starCount)"
        colorBar.isHidden = color == nil
        colorBar.backgroundColor = color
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
    var index = 0 {
        didSet { if let t = session, index >= 0, index < rows.count { Self.resume = (t, rows[index].p) } }
    }
    var session: UUID?
    /// The image the open viewer is on, so a rebuilt viewer resumes there (#74 item 14).
    static var resume: (token: UUID, path: String)?
    var isV3 = false
    var allLabels = false
    var autoplay = false
    var pose = ""
    var selected: Set<Int> = []
    var onSelectionChanged: ((Set<Int>) -> Void)?
    var onClose: (() -> Void)?
    /// A swipe-to-close started: line the grid up behind the viewer now, so it is already in place
    /// when it shows through (Photos does this; no jump after the viewer is gone).
    var onPeekGrid: (() -> Void)?
    private var peeked = false
    var onFilter: ((ViewerFilter) -> Void)?
    /// Asks the grid behind for its next page when the viewer nears the last loaded image (#78).
    var onNearEnd: (() -> Void)?
    var moreAfter = false
    /// True while the pager is mid-swipe or mid-animation: setViewControllers then aborts the app (crash 2026-11-09).
    private var pagerBusy = false
    private var clearSelButton: UIButton!
    private var infoButton: UIButton!
    private var nameToSelect: NSLayoutConstraint!
    private var nameToClear: NSLayoutConstraint!
    private var filmBands: [Int] = []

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
    /// Remaining indexes for a shuffled slideshow; refilled when empty.
    private var shuffleBag: [Int] = []
    private var closing = false
    private var statusObserver: NSObjectProtocol?

    // info chips (top), quick tag and label buttons (bottom)
    private struct Meta {
        var mix: String
        var char: String
        var chars: [String] = []
        var fz: String
        var labels: [String]
        var quick: Set<String>
        var loaded: Bool
    }
    private let chipFlow = FlowView()     // prompt id, pose labels, mix, character, style (wraps, shrinks)
    private let labelFlow = FlowView()    // your label buttons, above the stars
    private let quickFlow = FlowView()    // quick tags: own row under the stars, always one line
    private var labelAddButton: UIButton!
    private var metaCache: [String: Meta] = [:]
    private var metaTask: Task<Void, Never>?
    private var metaPath = ""
    private var metaStarted = false
    private var catalogReady = false
    /// #85: label + character chips of the images around the current one, from one /chips_batch call
    private var chipCache: [String: (labels: [String], chars: [String])] = [:]
    private var chipAsked = Set<String>()
    private var syncObserver: NSObjectProtocol?
    // char refs of website gens: max 2 thumbs above the stars, the rest behind +N
    private let refStack = UIStackView()
    private var refCache: [String: [WebRef]] = [:]
    private var refTask: Task<Void, Never>?
    private var refShown: [String] = []
    private let quickKeys = Prefs.viewerQuickTags ? Prefs.quickTagKeys : []
    private let labelButtons = Prefs.viewerQuickTags ? Prefs.labelButtons : []

    // controls that fade out after a while; a tap in the middle brings them back
    private var chrome: [UIView] = []
    private var chromeHidden = false
    private var hideTimer: Timer?
    private var edgeTap: UITapGestureRecognizer?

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
        labelAddButton = makeButton("tag.circle.fill", "viewer-addlabel")
        labelAddButton.showsMenuAsPrimaryAction = true
        labelAddButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in
            done(self?.recentLabelMenu() ?? [])
        }])
        selectButton = makeButton("checkmark.circle", "viewer-select")
        selectButton.addTarget(self, action: #selector(selectTapped), for: .touchUpInside)
        playButton = makeButton("play.circle.fill", "viewer-play")
        playButton.addTarget(self, action: #selector(playTapped), for: .touchUpInside)
        favButton = makeButton("heart", "viewer-fav")
        favButton.addTarget(self, action: #selector(favTapped), for: .touchUpInside)
        moreButton = makeButton("ellipsis.circle.fill", "viewer-more")
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.menu = buildMenu()
        // orange circle with an X next to the select button: clears the selection (#78), only while one exists
        clearSelButton = makeButton("xmark.circle.fill", "viewer-clearsel")
        clearSelButton.tintColor = .systemOrange
        clearSelButton.accessibilityLabel = "Clear selection"
        clearSelButton.addTarget(self, action: #selector(clearSelTapped), for: .touchUpInside)
        clearSelButton.isHidden = true

        let g = view.safeAreaLayoutGuide
        nameToSelect = nameLabel.trailingAnchor.constraint(equalTo: selectButton.leadingAnchor, constant: -6)
        nameToClear = nameLabel.trailingAnchor.constraint(equalTo: clearSelButton.leadingAnchor, constant: -6)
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
            labelAddButton.leadingAnchor.constraint(equalTo: close.trailingAnchor, constant: 2),
            labelAddButton.topAnchor.constraint(equalTo: g.topAnchor, constant: 6),
            clearSelButton.trailingAnchor.constraint(equalTo: selectButton.leadingAnchor, constant: -2),
            clearSelButton.topAnchor.constraint(equalTo: g.topAnchor, constant: 6),
            nameLabel.leadingAnchor.constraint(equalTo: labelAddButton.trailingAnchor, constant: 6),
            nameToSelect,
            nameLabel.centerYAnchor.constraint(equalTo: close.centerYAnchor),
        ])

        // info chips: pose labels, mix id, character, style labels (tap = filter the grid)
        setupFlow(chipFlow, rows: 2, font: 13)
        chipFlow.capRows = 3       // more than 3 lines at the smallest font: "+N" opens the rest
        chipFlow.accessibilityIdentifier = "viewer-chips"
        chipFlow.isHidden = true
        NSLayoutConstraint.activate([
            chipFlow.topAnchor.constraint(equalTo: close.bottomAnchor, constant: 4),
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
            selLabel.topAnchor.constraint(equalTo: chipFlow.bottomAnchor, constant: 6),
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
        // #84 / #106: hold a filmstrip thumb, then drag along it = select that run (like the grid's drag)
        let dragSel = UILongPressGestureRecognizer(target: self, action: #selector(filmDragSelect(_:)))
        dragSel.minimumPressDuration = 0.3
        film.addGestureRecognizer(dragSel)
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

        // prompt info: bottom-right, in the empty spot beside the quick tags (#78)
        infoButton = makeButton("text.alignleft", "viewer-promptinfo")
        infoButton.accessibilityLabel = "Prompt info"
        infoButton.addTarget(self, action: #selector(infoTapped), for: .touchUpInside)
        NSLayoutConstraint.activate([
            infoButton.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -8),
            Prefs.showFilmstrip
                ? infoButton.bottomAnchor.constraint(equalTo: film.topAnchor, constant: -4)
                : infoButton.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -6),
        ])

        // quick tags: their own row right above the filmstrip, every tag on one line (text shrinks)
        setupFlow(quickFlow, rows: 1, font: 13, trailing: infoButton.leadingAnchor)
        quickFlow.equalWidths = true
        quickFlow.accessibilityIdentifier = "viewer-tags"
        quickFlow.isHidden = quickKeys.isEmpty
        // your label buttons: at the bottom with the quick tags (right under them), up to 2 lines,
        // text shrinks as more are added and long names are shortened (#85; they used to sit above the stars)
        setupFlow(labelFlow, rows: 2, font: 13, trailing: infoButton.leadingAnchor)
        labelFlow.accessibilityIdentifier = "viewer-labelbuttons"
        labelFlow.isHidden = labelButtons.isEmpty
        let labelBottom = Prefs.showFilmstrip
            ? labelFlow.bottomAnchor.constraint(equalTo: film.topAnchor, constant: -6)
            : labelFlow.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8)
        NSLayoutConstraint.activate([
            labelBottom,
            quickFlow.bottomAnchor.constraint(equalTo: labelFlow.topAnchor, constant: labelButtons.isEmpty ? 0 : -4),
            starStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            starStack.bottomAnchor.constraint(equalTo: quickFlow.topAnchor, constant: -4),
        ])

        refStack.axis = .horizontal
        refStack.spacing = 4
        refStack.alignment = .center
        refStack.accessibilityIdentifier = "viewer-refs"
        refStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(refStack)
        NSLayoutConstraint.activate([
            refStack.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -8),
            refStack.bottomAnchor.constraint(equalTo: starStack.topAnchor, constant: -4),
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
            toastLabel.bottomAnchor.constraint(equalTo: starStack.topAnchor, constant: -8),
            toastLabel.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48),
            toastLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
        ])

        installGestures()
        chrome = [close, labelAddButton, nameLabel, selectButton, playButton, favButton, moreButton, selLabel,
                  film, starStack, refStack, chipFlow, labelFlow, quickFlow, clearSelButton, infoButton]

        statusObserver = NotificationCenter.default.addObserver(forName: .genStatus, object: nil, queue: .main) { [weak self] n in
            if let t = n.userInfo?["text"] as? String { self?.toast(t) }
        }

        syncObserver = NotificationCenter.default.addObserver(forName: .labelsSynced, object: nil, queue: .main) { [weak self] n in
            if let c = n.userInfo?["changes"] as? [String: [String: [String]]] { self?.applySync(c) }
        }

        updateChrome()
        Task { @MainActor in
            await RatingsStore.shared.refresh()
            self.updateChrome()
        }
        if autoplay { setPlaying(true) }
        bumpChrome()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        scrollFilm(animated: false)
        bumpChrome()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setPlaying(false)
        hideTimer?.invalidate()
        hideTimer = nil
        metaTask?.cancel()
    }

    deinit {
        timer?.invalidate()
        hideTimer?.invalidate()
        if let o = statusObserver { NotificationCenter.default.removeObserver(o) }
        if let o = syncObserver { NotificationCenter.default.removeObserver(o) }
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
        ClientLog.logIfError(text, where: "viewer")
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
        selLabel.isHidden = true   // replaced by the orange clear-selection X next to the select button (#78)
        selLabel.text = "  \(selected.count) selected  "
        let hasSel = !selected.isEmpty
        if clearSelButton.isHidden == hasSel {
            clearSelButton.isHidden = !hasSel
            nameToSelect.isActive = !hasSel
            nameToClear.isActive = hasSel
        }
        clearSelButton.accessibilityValue = "\(selected.count)"
        film?.reloadData()
        scrollFilm(animated: true)
        if index >= rows.count - 15 { onNearEnd?() }
        if metaPath != r.p {
            metaPath = r.p
            loadMeta()
            loadRefs()
        }
    }

    // MARK: char refs of website gens

    private func loadRefs() {
        refTask?.cancel()
        guard let r = currentRow else { return }
        renderRefs()
        if refCache[r.p] != nil { return }
        let p = r.p, h = r.h ?? ""
        refTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled,
                  let info = try? await API.get(WebRefInfo.self, "/web_ref_info", ["p": p, "h": h]),
                  !Task.isCancelled, let self = self else { return }
            if self.refCache.count > 300 { self.refCache = [:] }
            self.refCache[p] = info.refs
            if self.currentRow?.p == p { self.renderMeta() }
        }
    }

    private func renderRefs() {
        let refs = currentRow.flatMap { refCache[$0.p] } ?? []
        let key = refs.map(\.hash)
        if key == refShown { return }
        refShown = key
        for v in refStack.arrangedSubviews { v.removeFromSuperview() }
        for ref in refs.prefix(2) { refStack.addArrangedSubview(refThumb(ref)) }
        if refs.count > 2 {
            let more = UIButton(type: .system)
            more.setTitle("+\(refs.count - 2)", for: .normal)
            more.tintColor = .white
            more.backgroundColor = UIColor(white: 0.2, alpha: 0.9)
            more.layer.cornerRadius = 6
            more.accessibilityIdentifier = "viewer-ref-more"
            more.widthAnchor.constraint(equalToConstant: 32).isActive = true
            more.heightAnchor.constraint(equalToConstant: 52).isActive = true
            more.menu = UIMenu(children: refs.dropFirst(2).map { ref in
                UIAction(title: "Ref \(ref.id) (\(ref.count))") { [weak self] _ in self?.showRefGroup(ref.id) }
            })
            more.showsMenuAsPrimaryAction = true
            refStack.addArrangedSubview(more)
        }
    }

    private func refThumb(_ ref: WebRef) -> UIButton {
        let b = UIButton(type: .custom)
        b.imageView?.contentMode = .scaleAspectFill
        b.contentHorizontalAlignment = .fill
        b.contentVerticalAlignment = .fill
        b.clipsToBounds = true
        b.layer.cornerRadius = 6
        b.layer.borderWidth = 1
        b.layer.borderColor = UIColor(white: 1, alpha: 0.55).cgColor
        b.backgroundColor = UIColor(white: 0.25, alpha: 0.9)
        b.accessibilityIdentifier = "viewer-ref-" + ref.id
        b.accessibilityLabel = "Char ref " + ref.char
        b.widthAnchor.constraint(equalToConstant: 40).isActive = true
        b.heightAnchor.constraint(equalToConstant: 52).isActive = true
        guard !ref.path.isEmpty else {
            b.isEnabled = false      // this ref has no file on the PC
            return b
        }
        if let u = API.url("/web_ref_thumb", ["h": ref.hash]) {
            ImageLoader.shared.load(u) { [weak b] i in b?.setImage(i, for: .normal) }
        }
        b.addAction(UIAction { [weak self] _ in
            self?.openRefRows([Row(path: ref.path)], 0)
        }, for: .touchUpInside)
        return b
    }

    private func showRefGroup(_ id: String) {
        let sheet = RefGroupSheet(groupID: id) { [weak self] rows, i in self?.openRefRows(rows, i) }
        presentSheet(UIHostingController(rootView: sheet), large: true)
    }

    private func openRefRows(_ newRows: [Row], _ i: Int) {
        if playing { setPlaying(false) }
        let vc = ViewerVC()
        vc.rows = newRows
        vc.index = i
        vc.onClose = { [weak vc] in vc?.dismiss(animated: true) }
        vc.onFilter = { [weak self] f in
            self?.dismiss(animated: true) { self?.onFilter?(f) }
        }
        vc.modalPresentationStyle = .fullScreen
        (presentedViewController ?? self).present(vc, animated: true)
    }

    // MARK: auto-hide (controls fade out after a while, like a photo viewer)

    private func setChrome(hidden: Bool) {
        chromeHidden = hidden
        UIView.animate(withDuration: 0.2) {
            for v in self.chrome { v.alpha = hidden ? 0 : 1 }
        }
        if hidden {
            hideTimer?.invalidate()
            hideTimer = nil
        } else {
            bumpChrome()
        }
    }

    /// Restart the countdown. Called on every touch, so the controls stay while they are being used.
    private func bumpChrome() {
        hideTimer?.invalidate()
        hideTimer = nil
        let secs = Prefs.viewerAutoHideSecs
        guard !chromeHidden, secs > 0 else { return }
        hideTimer = Timer.scheduledTimer(withTimeInterval: secs, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            if self.presentedViewController != nil { self.bumpChrome(); return }   // a sheet is open
            self.setChrome(hidden: true)
        }
    }

    // MARK: info chips, quick tag and label buttons

    private func setupFlow(_ f: FlowView, rows: Int, font: CGFloat, trailing: NSLayoutXAxisAnchor? = nil) {
        f.maxRows = rows
        f.baseFont = font
        f.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(f)
        NSLayoutConstraint.activate([
            f.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            f.trailingAnchor.constraint(equalTo: trailing ?? view.safeAreaLayoutGuide.trailingAnchor,
                                        constant: trailing == nil ? -8 : -4),
        ])
    }

    /// "+ Label" dropdown: the last 5 labels added (check = on this image, tap toggles), then More...
    private func recentLabelMenu() -> [UIMenuElement] {
        guard let r = currentRow else { return [] }
        // with a selection the recents work on every selected image (check = on all of them)
        let targets = labelTargets
        let multi = !selected.isEmpty
        let have = multi ? targets.dropFirst().reduce(Set(meta(for: targets.first ?? r).labels)) { $0.intersection(meta(for: $1).labels) }
                         : Set(meta(for: r).labels)
        var items: [UIMenuElement] = RecentLabels.list.map { l in
            UIAction(title: l, state: have.contains(l) ? .on : .off) { [weak self] _ in
                if multi {
                    self?.applyLabels(targets, adds: have.contains(l) ? [] : [l], removes: have.contains(l) ? [l] : [])
                } else {
                    self?.toggleLabel(l)
                }
            }
        }
        items.append(UIAction(title: "More...", image: UIImage(systemName: "tag")) { [weak self] _ in
            self?.showLabelSheet()
        })
        return items
    }

    /// The label sheet works on every selected image when there is a selection, else on this image.
    private var labelTargets: [Row] {
        let sel = selected.sorted().filter { $0 >= 0 && $0 < rows.count }.map { rows[$0] }
        if !sel.isEmpty { return sel }
        return currentRow.map { [$0] } ?? []
    }

    private func showLabelSheet() {
        let targets = labelTargets
        guard let first = targets.first else { return }
        // a check = on every target image
        let have = targets.dropFirst().reduce(Set(meta(for: first).labels)) { $0.intersection(meta(for: $1).labels) }
        var counts: [String: Int] = [:]
        for t in targets { for l in Set(meta(for: t).labels) { counts[l, default: 0] += 1 } }
        let sheet = TabbedLabelSheet(current: have, have: counts) { [weak self] adds, removes in
            self?.applyLabels(targets, adds: adds, removes: removes)
        }
        let host = UIHostingController(rootView: sheet)
        host.modalPresentationStyle = .pageSheet
        present(host, animated: true)
        if targets.count > 1 { toast("Labels for \(targets.count) selected images") }
    }

    /// Save from the label sheet: /label_batch per op (100 paths a call), for every target image.
    private func applyLabels(_ targets: [Row], adds: [String], removes: [String]) {
        let paths = targets.map { $0.p }
        let batch = UUID().uuidString       // one Save = one undo step
        Task { @MainActor in
            // #107: what the server refused never shows as applied. `ok` = (op, label) -> images it took
            // (or that wait in the retry queue).
            var refused: [String: Int] = [:]        // label -> images
            var queued = 0
            var ok: [(op: String, label: String, paths: [String])] = []
            for (list, op) in [(adds, "add"), (removes, "remove")] where !list.isEmpty {
                var took: [String: [String]] = [:]
                var i = 0
                while i < paths.count {
                    let chunk = Array(paths[i..<min(i + 100, paths.count)])
                    i += 100
                    var tries = [list]
                    while !tries.isEmpty {
                        let labels = tries.removeFirst()
                        do {
                            let d = try await API.postJSONLoose("/label_batch", ["paths": chunk, "labels": labels, "op": op], timeout: 180)
                            let res = (d["results"] as? [String: Any]) ?? [:]
                            let good = chunk.filter { (res[$0] as? Bool) ?? ((d["ok"] as? Bool) ?? true) }
                            for l in labels {
                                took[l, default: []] += good
                                if good.count < chunk.count { refused[l, default: 0] += chunk.count - good.count }
                            }
                            var changed: [String: [String]] = [:]
                            for pair in (d["changes"] as? [[String]]) ?? [] where pair.count == 2 {
                                changed[pair[1], default: []].append(pair[0])
                            }
                            for (l, ps) in changed { LabelUndo.shared.record(paths: ps, labels: [l], op: op, batch: batch) }
                        } catch {
                            if LabelRetry.isPermanent(error) {
                                // one unknown label used to drop the good ones sent with it: try them one by one
                                if labels.count > 1 { tries += labels.map { [$0] } }
                                else { for l in labels { refused[l, default: 0] += chunk.count } }
                            } else {
                                LabelRetry.shared.enqueue(paths: chunk, labels: labels, op: op, error: error)
                                queued += chunk.count
                                for l in labels { took[l, default: []] += chunk }
                            }
                        }
                    }
                }
                for l in list { if let ps = took[l], !ps.isEmpty { ok.append((op: op, label: l, paths: ps)) } }
            }
            for o in ok {
                for p in o.paths {
                    guard let r = targets.first(where: { $0.p == p }) else { continue }
                    var m = self.meta(for: r)
                    m.labels.removeAll { $0 == o.label }
                    if o.op == "add" { m.labels.append(o.label) }
                    self.store(p, m)
                    self.noteLabelDelta(p, adds: o.op == "add" ? [o.label] : [], removes: o.op == "add" ? [] : [o.label])
                }
            }
            RecentLabels.push(ok.filter { $0.op == "add" }.map { $0.label })
            self.renderMeta()
            let n = targets.count == 1 ? "" : " on \(targets.count) images"
            let bad = refused.count + queued
            if !refused.isEmpty {
                self.toast("Refused: " + refused.keys.sorted().joined(separator: ", "))
            } else {
                self.toast(queued == 0 ? "Labels saved" + n : "\(queued) image(s) queued to retry")
            }
            // #84: always tell the grid (captions update, Hide after labeling applies to meta labels
            // too); "real" says whether a non-meta label was added (Unlabeled views drop only those).
            // One message per set of images, so labels the server took for all of them go together.
            for ps in Set(ok.map { $0.paths }) {
                let mine = ok.filter { $0.paths == ps }
                let a = mine.filter { $0.op == "add" }.map { $0.label }
                let rm = mine.filter { $0.op == "remove" }.map { $0.label }
                NotificationCenter.default.post(name: .imagesLabeled, object: nil,
                                                userInfo: ["paths": ps, "real": a.contains { !LabelCatalog.shared.isMeta($0) },
                                                           "adds": a, "removes": rm])
            }
            if targets.count > 1 && bad == 0 && Prefs.clearSelAfterLabel {
                self.selected.removeAll()
                self.onSelectionChanged?(self.selected)
                self.updateChrome()
            }
        }
    }

    private func pill(_ title: String, id: String, on: Bool = false, action: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.filled()
        c.attributedTitle = AttributedString(title, attributes: AttributeContainer(
            [.font: UIFont.systemFont(ofSize: 13, weight: .medium)]))
        c.cornerStyle = .capsule
        c.baseBackgroundColor = on ? .systemBlue : UIColor(white: 0.17, alpha: 0.92)
        c.baseForegroundColor = .white
        c.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 11, bottom: 5, trailing: 11)
        let b = UIButton(configuration: c)
        b.accessibilityIdentifier = id
        b.accessibilityLabel = title
        b.accessibilityValue = on ? "on" : "off"
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return b
    }

    private static let shortWords: [String: String] = [
        "average": "avg", "overweight": "ovrwght", "watermark": "wmark", "background": "bg", "character": "char",
        "missing": "miss", "fingers": "fngrs", "generated": "gen", "screenshot": "scrnsht",
        "photorealistic": "photoreal", "realistic": "real",
    ]
    private static let fillerWords: Set<String> = ["or", "and", "the", "of", "a", "an", "to", "with", "for", "only"]

    /// the words of a label that carry meaning, each shortened (long words lose their inner vowels);
    /// "impaint needed ..." starts with one "inp"
    private static func shortParts(_ name: String) -> [String] {
        var base = name
        if let i = base.firstIndex(of: "(") { base = String(base[..<i]) }
        var words = base.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            .filter { !fillerWords.contains($0) }
        var out: [String] = []
        if words.count > 2, ["impaint", "inpaint"].contains(words[0]), words[1] == "needed" {
            out.append("inp")
            words.removeFirst(2)
        }
        for w in words {
            if let k = shortWords[w] { out.append(k); continue }
            guard w.count > 6, let first = w.first else { out.append(w); continue }
            out.append(String((String(first) + w.dropFirst().filter { !"aeiou".contains($0) }).prefix(7)))
        }
        return out
    }

    /// #85: short button titles for long label names: "average overweight or bad body shape(i2i only)"
    /// -> "avg ovrwght". Names of 16 characters or fewer stay as they are. Each long name starts with
    /// its first two words; names that would read the same get more words until they differ. The toast
    /// still shows the full name.
    static func shortLabels(_ names: [String]) -> [String: String] {
        var parts: [String: [String]] = [:], take: [String: Int] = [:], out: [String: String] = [:]
        for n in names {
            let t = n.trimmingCharacters(in: .whitespaces)
            if t.count <= 16 { out[n] = t; continue }
            let p = shortParts(t)
            if p.isEmpty { out[n] = t; continue }
            parts[n] = p
            take[n] = min(p.count, p.first == "inp" ? 3 : 2)
        }
        for _ in 0..<8 {
            var seen: [String: [String]] = [:]
            for (_, v) in out { seen[v, default: []].append("") }      // short names kept as they are count too
            for (n, p) in parts { seen[p.prefix(take[n] ?? 2).joined(separator: " "), default: []].append(n) }
            var grew = false
            for (_, ns) in seen where ns.count > 1 {
                for n in ns where (take[n] ?? 0) < (parts[n]?.count ?? 0) { take[n] = (take[n] ?? 0) + 1; grew = true }
            }
            if !grew { break }
        }
        for (n, p) in parts { out[n] = p.prefix(take[n] ?? 2).joined(separator: " ") }
        return out
    }

    static func isStyleLabel(_ name: String) -> Bool {
        let l = name.trimmingCharacters(in: .whitespaces).lowercased()
        return l.hasSuffix("style") || l.hasSuffix("styles")
            || ["vibe transfer", "char ref", "cute", "anime screenshot"].contains(l)
    }

    private func meta(for r: Row) -> Meta {
        if let m = metaCache[r.p] { return m }
        // not looked up yet: what the row carries plus the batch chips (labels, characters)
        let c = chipCache[r.p]
        var m = Meta(mix: r.mid ?? "", char: "", fz: r.fz ?? "", labels: c?.labels ?? (allLabels ? [] : r.labels), quick: [], loaded: false)
        m.chars = c?.chars ?? []
        return m
    }

    /// #85: chips of the images around this one in ONE request answered from the server's memory, so
    /// label and character chips are there the moment an image shows (the per-image lookups in loadMeta
    /// take a second or more for an image seen for the first time). Older server: fails, nothing changes.
    private func prefetchChips() {
        guard index >= 0, index < rows.count else { return }
        let cur = rows[index].p
        // 20 back, 180 ahead in one call (the server answers 200 images in about 16 ms)
        let want = rows[max(0, index - 20)..<min(rows.count, index + 181)].map { $0.p }
            .filter { !$0.isEmpty && !chipAsked.contains($0) }
        // asked when the current image is missing, or once 40 images around it are
        guard !want.isEmpty, want.contains(cur) || want.count >= 40 else { return }
        if chipAsked.count > 3000 { chipAsked.removeAll(); chipCache.removeAll() }
        chipAsked.formUnion(want)
        Task { @MainActor [weak self] in
            let d = try? await API.postJSON("/chips_batch", ["paths": want], timeout: 15)
            guard let self = self else { return }
            guard let chips = d?["chips"] as? [String: [String: Any]] else {
                self.chipAsked.subtract(want)
                return
            }
            for (p, c) in chips {
                self.chipCache[p] = ((c["labels"] as? [String]) ?? [], (c["chars"] as? [String]) ?? [])
            }
            if let r = self.currentRow, chips[r.p] != nil, self.metaCache[r.p] == nil { self.renderMeta() }
        }
    }

    /// #85: labels changed in DOpus (LabelSync): this viewer's images take the server's list.
    private func applySync(_ changes: [String: [String: [String]]]) {
        var hit = false
        for r in rows {
            guard let synced = LabelSync.match(r.n, changes)?["l"] else { continue }
            let all = withLabelDelta(r.p, synced)
            if var m = metaCache[r.p] { m.labels = all; metaCache[r.p] = m }
            chipCache[r.p] = (all, chipCache[r.p]?.chars ?? [])
            if r.p == currentRow?.p { hit = true }
        }
        if hit { renderMeta() }
    }

    /// #103: label changes made in this viewer, per image, until the server's list shows them.
    private var labelDelta: [String: (adds: Set<String>, removes: Set<String>)] = [:]

    private func noteLabelDelta(_ p: String, adds: [String], removes: [String]) {
        guard !adds.isEmpty || !removes.isEmpty else { return }
        if labelDelta.count > 300 { labelDelta.removeAll() }
        var d = labelDelta[p] ?? (adds: Set<String>(), removes: Set<String>())
        for l in adds { d.adds.insert(l); d.removes.remove(l) }
        for l in removes { d.removes.insert(l); d.adds.remove(l) }
        labelDelta[p] = d
    }

    /// The server's labels with this viewer's pending changes applied; a change the server already
    /// shows is forgotten.
    private func withLabelDelta(_ p: String, _ server: [String]) -> [String] {
        guard let d = labelDelta[p] else { return server }
        if d.adds.isSubset(of: Set(server)) && d.removes.isDisjoint(with: server) {
            labelDelta[p] = nil
            return server
        }
        return server.filter { !d.removes.contains($0) } + d.adds.sorted().filter { !server.contains($0) }
    }

    private func store(_ p: String, _ m: Meta) {
        if metaCache.count > 300 { metaCache.removeAll() }
        metaCache[p] = m
    }

    private func renderMeta() {
        guard let r = currentRow else { return }
        let m = meta(for: r)
        var chips: [FlowView.Item] = []
        func chip(_ title: String, _ id: String, _ f: ViewerFilter, on: Bool = false, bg: UIColor? = nil) {
            // tap = the Settings default for this chip type; hold = This view / Everywhere / Copy
            let kind: String, value: String
            switch f {
            case .mix(let v): kind = "mix"; value = v
            case .char(let v): kind = "char"; value = v
            case .label(let v): kind = "label"; value = v
            case .prompt(let v): kind = "prompt"; value = v
            case .everywhere: kind = "prompt"; value = title
            }
            // prompt id chip too: hold = This view / Everywhere / Copy, tap = Settings default
            let tapF: ViewerFilter = Prefs.chipEverywhere(kind) ? .everywhere(f) : f
            var menu: UIMenu? = nil
            if case .everywhere = f {} else {
                menu = UIMenu(children: [
                    UIAction(title: "This view", image: UIImage(systemName: "rectangle.stack")) { [weak self] _ in
                        self?.setPlaying(false); self?.onFilter?(f)
                    },
                    UIAction(title: "Everywhere", image: UIImage(systemName: "globe")) { [weak self] _ in
                        self?.setPlaying(false); self?.onFilter?(.everywhere(f))
                    },
                    UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { _ in Clip.copy(value) },
                ])
            }
            chips.append(FlowView.Item(title: title, id: id, on: on, bg: bg, action: { [weak self] in
                self?.setPlaying(false)
                self?.onFilter?(tapF)
            }, menu: menu))
        }
        if !m.fz.isEmpty { chip("Prompt " + m.fz + " ›", "viewer-chip-prompt", .prompt(m.fz), on: true) }
        let webRefs = refCache[r.p] ?? []
        for ref in webRefs.prefix(2) {
            chips.append(FlowView.Item(title: "Ref " + ref.id + " ›", id: "viewer-chip-ref-" + ref.id,
                                       tint: UIColor.systemTeal, bg: UIColor.systemTeal.withAlphaComponent(0.55),
                                       action: { [weak self] in self?.showRefGroup(ref.id) }))
        }
        let catalog = LabelCatalog.shared
        if (Prefs.chipPose || allLabels) && catalogReady {
            // label_groups.txt order: Pose, Secondary pose, Framing, Model, Request type, Cross model gen
            // first (each group its own color), then every other label as before
            let groups = LabelGroups.shared
            let pose = m.labels.filter { !Self.isStyleLabel($0) && (allLabels || !catalog.isMeta($0) || groups.chipRank($0) != nil) }
            for l in pose.sorted(by: { (groups.chipRank($0) ?? Int.max) < (groups.chipRank($1) ?? Int.max) }) {
                chip(l, "viewer-chip-label-" + l, .label(l), bg: groups.chipColor(l))
            }
        }
        if Prefs.chipMix && !m.mix.isEmpty { chip("Mix " + m.mix, "viewer-chip-mix", .mix(m.mix)) }
        if Prefs.chipChar {
            // every character of a multi-character image (#72)
            let cs = m.chars.isEmpty ? (m.char.isEmpty ? [] : [m.char]) : m.chars
            for c in cs { chip(c, "viewer-chip-char-" + c, .char(c)) }
        }
        if Prefs.chipStyle || allLabels {
            for l in m.labels where Self.isStyleLabel(l) { chip(l, "viewer-chip-label-" + l, .label(l)) }
        }
        chipFlow.set(chips)
        chipFlow.isHidden = chips.isEmpty
        renderRefs()

        let shorts = Self.shortLabels(labelButtons)
        labelFlow.set(labelButtons.map { l in
            let on = m.labels.contains(l)
            let short = shorts[l] ?? l
            return FlowView.Item(title: on ? short + " ✓" : short, id: "viewer-lb-" + l, on: on) { [weak self] in
                self?.toggleLabel(l)
            }
        })
        quickFlow.set(quickKeys.map { k in
            let title = QuickTags.all.first(where: { $0.key == k })?.title ?? k
            let on = m.quick.contains(k)
            return FlowView.Item(title: on ? title + " ✓" : title, id: "viewer-qt-" + k, on: on,
                                 tint: .systemOrange) { [weak self] in
                self?.toggleQuick(k)
            }
        })
    }

    /// Show what the row already carries at once, then ask the server for the rest. While stepping
    /// through images the lookups wait a moment and are dropped if the user has already moved on.
    private func loadMeta() {
        renderMeta()
        prefetchChips()
        metaTask?.cancel()
        guard let r = currentRow else { return }
        let wantPrompt = Prefs.chipMix || Prefs.chipChar
        let wantLabels = allLabels || Prefs.chipPose || Prefs.chipStyle || !labelButtons.isEmpty
        let wantQuick = !quickKeys.isEmpty
        if metaCache[r.p]?.loaded == true && (catalogReady || !wantLabels) { return }
        guard wantPrompt || wantLabels || wantQuick else { return }
        let p = r.p
        let v3 = isV3
        let first = !metaStarted
        metaStarted = true
        metaTask = Task { @MainActor [weak self] in
            if !first { try? await Task.sleep(nanoseconds: 180_000_000) }
            guard let self = self, !Task.isCancelled else { return }
            var m = self.meta(for: r)
            // The three lookups run side by side. They used to run one after another (about 1 s per
            // image, most of it the quick tag lookup); "h" lets the server skip reading the hash
            // from the file for that one.
            async let labelsReq: Any? = wantLabels ? (try? await API.getAny("/imglabels", ["p": p])) : nil
            async let quickReq: Any? = wantQuick
                ? (try? await API.getAny("/quicktag_membership", ["p": p, "v3": v3 ? "1" : "", "h": r.h ?? ""])) : nil
            async let promptReq: [String: Any]? = wantPrompt ? (try? await API.promptJSON(p, v3: v3)) : nil
            if wantLabels {
                await LabelCatalog.shared.load(v3: v3)
                await LabelGroups.shared.loadFile()
                // label chips need only the catalog: shown now, not after the slower lookups below
                if !self.catalogReady {
                    self.catalogReady = true
                    if self.currentRow?.p == p { self.renderMeta() }
                }
            }
            let labelsAny = await labelsReq
            let quickAny = await quickReq
            let promptAny = await promptReq
            if Task.isCancelled { return }
            if let d = labelsAny as? [String: Any], let l = d["labels"] as? [String] { m.labels = l }
            if let d = quickAny as? [String: Any] { m.quick = Set((d["lists"] as? [String]) ?? []) }
            if let d = promptAny {
                if let s = d["mix_id"] as? String, !s.isEmpty { m.mix = s }
                let c1 = (d["character"] as? String) ?? "", cs = (d["characters"] as? [String]) ?? []
                if !c1.isEmpty || !cs.isEmpty {
                    m.char = c1
                    m.chars = cs
                } else if m.chars.isEmpty, let q = self.chipCache[p] {
                    m.chars = q.chars      // nothing found in the prompt: keep the batch chip
                }
                if m.fz.isEmpty, let f = (d["fz"] as? String) ?? (d["pid3"] as? String) { m.fz = f }
            }
            // a button tapped while this was loading already changed the stored copy: keep that part.
            // #103: labels = the server's full list plus this viewer's own changes on top; the stored
            // copy could hold only the labels just added (it was made before the full list arrived)
            let serverLabels = (labelsAny as? [String: Any])?["labels"] as? [String]
            if let now = self.metaCache[p] {
                m.quick = now.quick
                m.labels = serverLabels.map { self.withLabelDelta(p, $0) } ?? now.labels
            } else if let s = serverLabels {
                m.labels = self.withLabelDelta(p, s)
            }
            m.loaded = true
            self.store(p, m)
            if self.currentRow?.p == p { self.renderMeta() }
        }
    }

    private func toggleQuick(_ key: String) {
        guard let r = currentRow else { return }
        let on = !meta(for: r).quick.contains(key)
        let title = QuickTags.all.first(where: { $0.key == key })?.title ?? key
        let v3 = isV3
        Task { @MainActor in
            do {
                try await API.postJSON(on ? "/quicktag_append" : "/quicktag_remove", ["path": r.p, "list": key, "v3": v3])
                var m = self.meta(for: r)
                if on { m.quick.insert(key) } else { m.quick.remove(key) }
                self.store(r.p, m)
                if self.currentRow?.p == r.p { self.renderMeta() }
                self.toast(title + (on ? " added" : " removed"))
                if on && Prefs.advanceLabel { self.advance(from: r.p) }
            } catch {
                self.toast(title + " failed: " + error.localizedDescription)
            }
        }
    }

    private func toggleLabel(_ label: String) {
        guard let r = currentRow else { return }
        let on = !meta(for: r).labels.contains(label)
        Task { @MainActor in
            do {
                let d = try await API.postJSON("/label", ["path": r.p, "label": label, "op": on ? "add" : "remove"])
                var m = self.meta(for: r)
                self.noteLabelDelta(r.p, adds: on ? [label] : [], removes: on ? [] : [label])
                if let now = d["labels"] as? [String] { m.labels = self.withLabelDelta(r.p, now) }
                else if on { m.labels.append(label) }
                else { m.labels.removeAll { $0 == label } }
                self.store(r.p, m)
                if self.currentRow?.p == r.p { self.renderMeta() }
                self.toast((on ? "Added " : "Removed ") + label)
                if on { RecentLabels.push(label) }
                if (d["changed"] as? Bool) ?? true {
                    LabelUndo.shared.record(paths: [r.p], labels: [label], op: on ? "add" : "remove")
                }
                if on && Prefs.advanceLabel { self.advance(from: r.p) }
                // #107: always tell the grid which label changed (removals and meta labels too), like the label sheet
                NotificationCenter.default.post(name: .imagesLabeled, object: nil,
                                                userInfo: ["paths": [r.p], "real": on && !LabelCatalog.shared.isMeta(label),
                                                           "adds": on ? [label] : [String](), "removes": on ? [String]() : [label]])
            } catch {
                LabelRetry.shared.enqueue(paths: [r.p], labels: [label], op: on ? "add" : "remove", error: error)
                self.toast("Label failed, will retry: " + error.localizedDescription)
            }
        }
    }

    private func scrollFilm(animated: Bool) {
        guard film != nil, !film.isHidden, index >= 0, index < rows.count else { return }
        film.scrollToItem(at: IndexPath(item: index, section: 0), at: .centeredHorizontally, animated: animated)
    }

    /// UIKit aborts the app if setViewControllers runs while the pager is still settling a swipe
    /// (crash 2026-11-09: edge tap during a swipe), so a jump is dropped until the pager is idle.
    /// Not isTracking: a tap's action runs while the finger still counts as tracking, so checking it
    /// dropped EVERY edge tap (regression from fd48019). Only a real swipe (dragging / settling) blocks.
    private var pagerIdle: Bool {
        guard !pagerBusy, let s = pagerScroll else { return !pagerBusy }
        return !s.isDragging && !s.isDecelerating
    }

    func goTo(_ i: Int, animated: Bool) {
        guard i != index || currentPage == nil, pagerIdle, let p = page(i) else { return }
        let dir: UIPageViewController.NavigationDirection = i >= index ? .forward : .reverse
        index = i
        if animated {
            pagerBusy = true
            pager.setViewControllers([p], direction: dir, animated: true) { [weak self] _ in self?.pagerBusy = false }
        } else {
            pager.setViewControllers([p], direction: dir, animated: false, completion: nil)
        }
        updateChrome()
    }

    /// The grid behind loaded another page: take the new rows if they extend the ones the viewer has.
    func appendRows(_ newRows: [Row]) {
        guard newRows.count > rows.count, !rows.isEmpty,
              newRows[rows.count - 1].p == rows[rows.count - 1].p, newRows[0].p == rows[0].p else { return }
        rows = newRows
        filmBands = []
        film?.reloadData()
    }

    // MARK: slideshow

    private func setPlaying(_ on: Bool) {
        playing = on
        timer?.invalidate()
        timer = nil
        UIApplication.shared.isIdleTimerDisabled = on
        playButton?.setImage(UIImage(systemName: on ? "pause.circle.fill" : "play.circle.fill", withConfiguration: symCfg),
                             for: .normal)
        if on {
            if shuffleSlideshow { resetShuffleBag() } else { shuffleBag = [] }
        }
        if on && rows.count > 1 {
            timer = Timer.scheduledTimer(withTimeInterval: slideSecs, repeats: true) { [weak self] _ in
                guard let self = self, self.rows.count > 1 else { return }
                self.goTo(self.nextSlideIndex(), animated: true)
            }
        }
    }

    /// Slideshow order: straight ahead, or shuffled with no repeat until every image has shown.
    private var shuffleSlideshow: Bool { UserDefaults.standard.bool(forKey: "slideshowShuffle") }

    private func resetShuffleBag() {
        shuffleBag = Array(rows.indices).filter { $0 != index }.shuffled()
    }

    private func nextSlideIndex() -> Int {
        guard shuffleSlideshow else { return (index + 1) % rows.count }
        if shuffleBag.isEmpty { resetShuffleBag() }
        guard !shuffleBag.isEmpty else { return index }
        return shuffleBag.removeLast()
    }

    @objc private func playTapped() {
        setPlaying(!playing)
        toast(playing ? "Slideshow \(Int(slideSecs)) s" : "Slideshow stopped")
    }

    /// Settings > "Go to the next image by itself": step forward a moment after something was added,
    /// unless the user has already moved to another image.
    private func advance(from p: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self = self, self.currentRow?.p == p, self.index + 1 < self.rows.count else { return }
            self.goTo(self.index + 1, animated: true)
        }
    }

    // MARK: selection, rating and favorite

    @objc private func selectTapped() { toggleSelect() }

    @objc private func clearSelTapped() {
        selected.removeAll()
        onSelectionChanged?(selected)
        updateChrome()
        toast("Selection cleared")
    }

    @objc private func infoTapped() { showPrompt() }

    private func toggleSelect() {
        if selected.contains(index) { selected.remove(index) } else { selected.insert(index) }
        onSelectionChanged?(selected)
        updateChrome()
    }

    // #84 / #106: drag-select along the filmstrip. The run from the first thumb to the one under the
    // finger is added to what was selected before (dragging back shrinks it again); near an edge the
    // strip scrolls on its own.
    private var dragStart = -1
    private var dragBase: Set<Int> = []

    @objc private func filmDragSelect(_ g: UILongPressGestureRecognizer) {
        let p = g.location(in: film)
        switch g.state {
        case .began:
            guard let ip = film.indexPathForItem(at: p) else { return }
            dragStart = ip.item
            dragBase = selected
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            applyDrag(ip.item)
        case .changed:
            guard dragStart >= 0 else { return }
            let x = p.x - film.contentOffset.x
            if x < 40 || x > film.bounds.width - 40 {
                let dx: CGFloat = x < 40 ? -14 : 14
                let maxX = max(0, film.contentSize.width - film.bounds.width)
                film.contentOffset.x = min(maxX, max(0, film.contentOffset.x + dx))
            }
            if let ip = film.indexPathForItem(at: g.location(in: film)) { applyDrag(ip.item) }
        default:
            if dragStart >= 0 { toast("\(selected.count) selected") }
            dragStart = -1
        }
    }

    private func applyDrag(_ to: Int) {
        let lo = min(dragStart, to), hi = max(dragStart, to)
        let next = dragBase.union(lo...hi)
        guard next != selected else { return }
        selected = next
        onSelectionChanged?(selected)
        film.reloadData()
        updateChrome()
    }

    @objc private func starTapped(_ b: UIButton) {
        guard let r = currentRow else { return }
        let cur = RatingsStore.shared.star(r.p, fallback: r.stars)
        let value = (b.tag == cur) ? 0 : b.tag
        RatingsStore.shared.setStar(r.p, value)
        updateChrome()
        if value > 0 {
            NotificationCenter.default.post(name: .imagesRated, object: nil, userInfo: ["paths": [r.p]])
        }
        if value > 0 && Prefs.advanceRate { advance(from: r.p) }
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
        if now && Prefs.advanceFav { advance(from: r.p) }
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
        case .queueJob:
            var withLabels = r
            withLabels.labels = meta(for: r).labels
            let m = JobQueue.model(of: withLabels, path: r.p, v3: isV3)
            toast(JobQueue.shared.add(r.p, model: m) ? "Queued for job (\(JobQueue.shared.paths.count))" : "Already queued")
        case .promptInfo: showPrompt()
        case .labels: showLabels()
        case .zoom: currentPage?.toggleZoom()
        case .close: closeTapped()
        case .copyPC: run("Copy to PC") { try await API.postJSON("/copyimage", ["path": r.p]); return "Image copied on the PC" }
        case .copyImage: copyImageToClipboard(r)
        }
    }

    /// Phone clipboard gets the original PNG bytes (keeps the NAI metadata), else the shown image.
    private func copyImageToClipboard(_ r: Row) {
        toast("Copying...")
        Task { @MainActor in
            var data: Data? = nil
            if let u = API.urlItems("/img", [("p", r.p), ("dl", "1")]) {
                data = (try? await URLSession.shared.data(from: u))?.0
            }
            if let d = data, !d.isEmpty {
                let type = r.p.lowercased().hasSuffix(".png") ? "public.png"
                    : (r.p.lowercased().hasSuffix(".webp") ? "org.webmproject.webp" : "public.jpeg")
                UIPasteboard.general.setData(d, forPasteboardType: type)
                self.toast("Image copied")
            } else if let img = self.currentPage?.currentImage {
                UIPasteboard.general.image = img
                self.toast("Image copied")
            } else {
                self.toast("Image not loaded yet")
            }
        }
    }

    private func showFileInfo() {
        guard let r = currentRow else { return }
        var date = "unknown"
        if let d = r.d {
            let f = DateFormatter()
            f.dateStyle = .medium
            f.timeStyle = .short
            date = f.string(from: Date(timeIntervalSince1970: d))
        }
        // #106: plus the NAI gens source file (found by signed_hash on the PC), other copies and notes
        Task { @MainActor in
            var src = "", others: [String] = [], notes: [String] = []
            if let d = try? await API.getAny("/mg_fileinfo", ["p": r.p, "h": r.h ?? ""]) as? [String: Any] {
                src = d["source"] as? String ?? ""
                others = d["others"] as? [String] ?? []
                notes = d["notes"] as? [String] ?? []
            }
            var msg = "Name\n\(r.n)\n\nDate\n\(date)\n\nThis album\n\(r.p)"
            msg += "\n\nNAI gens (source)\n" + (src.isEmpty ? "not found" : src)
            if !others.isEmpty { msg += "\n\nOther links (same file)\n" + others.joined(separator: "\n") }
            if !notes.isEmpty { msg += "\n\nNotes\n" + notes.joined(separator: "\n") }
            let a = UIAlertController(title: "File info", message: msg, preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "Copy path", style: .default) { _ in Clip.copy(r.p) })
            if !src.isEmpty {
                // Clip.copy also puts it on the PC clipboard (Settings: send to PC)
                a.addAction(UIAlertAction(title: "Copy NAI gens path", style: .default) { _ in Clip.copy(src) })
            }
            a.addAction(UIAlertAction(title: "OK", style: .cancel))
            self.present(a, animated: true)
        }
    }

    /// Copy to PC > Paste + Alt keys: the PC copies the image, pastes it into NovelAI and presses the keys.
    private func pasteOnPC(_ path: String, keys: String, title: String) {
        toast(title + "...")
        Task { @MainActor in
            do {
                let d = try await API.postJSON("/copyimage", ["path": path, "keys": keys])
                if d["pasted"] as? Bool == false {
                    self.toast("Copied on the PC, not pasted: " + ((d["note"] as? String) ?? "NovelAI not in front"))
                } else {
                    self.toast(title + " sent")
                }
            } catch {
                self.toast(title + " failed: " + error.localizedDescription)
            }
        }
    }

    /// #94: Immich album picker (same sheet as the selection bar's) for the image on screen
    private func showImmichPicker() {
        guard let r = currentRow else { return }
        let sheet = AlbumPickerSheet { [weak self] albums in
            guard !albums.isEmpty else { return }
            self?.run("Immich") {
                try await API.postJSON("/immich_add_paths", ["paths": [r.p], "albums": albums], timeout: 180)
                return "Added to " + albums.joined(separator: ", ")
            }
        }
        presentSheet(UIHostingController(rootView: sheet), large: true)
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

    /// Same options as the last gen started from the Generate sheet, on this image.
    private func genLast() {
        guard let r = currentRow, let o = GenOptions.last else { return }
        toast(o.preset.title + ": sending...")
        let pose = self.pose
        Task { @MainActor in
            self.toast(await GenService.send(rows: [r], pose: pose, opts: o))
        }
    }

    private func buildMenu() -> UIMenu {
        var elements: [UIMenuElement] = [
            UIAction(title: "Undo label change", image: UIImage(systemName: "arrow.uturn.backward")) { [weak self] _ in
                Task { @MainActor in
                    let msg = await LabelUndo.shared.undoLast()
                    self?.metaCache.removeAll()
                    self?.metaPath = ""
                    self?.updateChrome()
                    self?.toast(msg)
                }
            },
        ]
        for id in OrderList.viewerMenu.visible {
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
            case "fileInfo":
                // #74 item 8: filename, date, path on disk
                elements.append(UIAction(title: "File info", image: UIImage(systemName: "info.circle")) { [weak self] _ in
                    self?.showFileInfo()
                })
            case "copyPC":
                // Copy to PC group: plain copy, or copy + paste into NovelAI + Alt keys (the PC's ES paste
                // cycler modes, plus Alt+C). The server pastes only while NovelAI is the PC's active window.
                let plain = UIAction(title: "Copy image", image: UIImage(systemName: "desktopcomputer")) { [weak self] _ in
                    guard let r = self?.currentRow else { return }
                    self?.run("Copy to PC") { try await API.postJSON("/copyimage", ["path": r.p]); return "Image copied on the PC" }
                }
                let pastes: [(String, String)] = [("c", "Paste + Alt+C"), ("mi", "Paste + Alt+M, Alt+I"),
                                                  ("m", "Paste + Alt+M"), ("i", "Paste + Alt+I")]
                let keyed: [UIMenuElement] = pastes.map { k, title in
                    UIAction(title: title, image: UIImage(systemName: "keyboard")) { [weak self] _ in
                        guard let r = self?.currentRow else { return }
                        self?.pasteOnPC(r.p, keys: k, title: title)
                    }
                }
                elements.append(UIMenu(title: "Copy to PC", image: UIImage(systemName: "desktopcomputer"),
                                       children: [plain as UIMenuElement] + keyed))
            case "copy":
                let name = UIAction(title: "Filename") { [weak self] _ in self?.perform(.copyName) }
                let path = UIAction(title: "Path") { [weak self] _ in
                    if let r = self?.currentRow { Clip.copy(r.p); self?.toast("Copied path") }
                }
                let hash = UIAction(title: "Hash") { [weak self] _ in
                    if let r = self?.currentRow { Clip.copy(r.h ?? ""); self?.toast((r.h ?? "").isEmpty ? "No hash" : "Copied hash") }
                }
                elements.append(UIMenu(title: "Copy", image: UIImage(systemName: "doc.on.doc"), children: [name, path, hash]))
            case "immich":
                // #94: pick an Immich album (or type a new one) for this image
                elements.append(UIAction(title: "Add to Immich album", image: UIImage(systemName: "photo.on.rectangle.angled")) { [weak self] _ in
                    self?.showImmichPicker()
                })
            case "cref":
                elements.append(UIAction(title: "Register as char ref", image: UIImage(systemName: "person.crop.square")) { [weak self] _ in self?.perform(.registerCref) })
            case "vibe":
                elements.append(UIAction(title: "Register as vibe", image: UIImage(systemName: "sparkles")) { [weak self] _ in self?.perform(.registerVibe) })
            case "queueJob", "queueLater":
                elements.append(UIAction(title: "Queue for later", image: UIImage(systemName: "tray.and.arrow.down")) { [weak self] _ in self?.perform(.queueJob) })
            case "copyImage":
                elements.append(UIAction(title: "Copy image", image: UIImage(systemName: "doc.on.doc.fill")) { [weak self] _ in self?.perform(.copyImage) })
            case "slideshowSpeed":
                let speeds: [Double] = [1, 2, 3, 5, 10, 20, 30]
                let now = slideSecs
                var slideItems: [UIMenuElement] = speeds.map { s in
                    UIAction(title: "\(Int(s)) s", state: abs(s - now) < 0.01 ? .on : .off) { [weak self] _ in
                        UserDefaults.standard.set(s, forKey: "slideshowSecs")
                        if self?.playing == true { self?.setPlaying(true) }
                        self?.moreButton.menu = self?.buildMenu()
                        self?.toast("Slideshow \(Int(s)) s")
                    }
                }
                slideItems.append(UIAction(title: "Shuffle", image: UIImage(systemName: "shuffle"),
                                           state: shuffleSlideshow ? .on : .off) { [weak self] _ in
                    guard let self = self else { return }
                    let on = !self.shuffleSlideshow
                    UserDefaults.standard.set(on, forKey: "slideshowShuffle")
                    if self.playing { self.setPlaying(true) }
                    self.moreButton.menu = self.buildMenu()
                    self.toast(on ? "Shuffle on" : "Shuffle off")
                })
                elements.append(UIMenu(title: "Slideshow speed", image: UIImage(systemName: "timer"),
                                       children: slideItems))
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
        if let last = GenOptions.last, GenOptions.Preset.available(v3: isV3).contains(last.preset) {
            gens.append(UIAction(title: "Again: " + last.summary, image: UIImage(systemName: "repeat")) { [weak self] _ in self?.genLast() })
        }
        gens.append(UIAction(title: "Generate with options...", image: UIImage(systemName: "slider.horizontal.3")) { [weak self] _ in self?.showGenSheet() })
        // #84 Set as template: saved in char gen as "<char> <seed>"; a gen job loads it with template=<name>
        let presets: [(String, String)] = [
            ("mix", "Char + mix"),
            ("mix_settings", "Char + mix + settings"),
            ("full", "+ clothes, background, lips/glasses"),
            ("mix_settings_vibe", "Char + mix + settings + vibe"),
            ("full_vibe", "+ clothes, bg, lips/glasses + vibe"),
        ]
        gens.append(UIMenu(title: "Set as template", image: UIImage(systemName: "square.on.square.dashed"),
                           children: presets.map { key, title in
            UIAction(title: title) { [weak self] _ in self?.saveTemplate(key) }
        }))
        elements.append(UIMenu(title: "Generate", options: .displayInline, children: gens))
        return UIMenu(children: elements)
    }

    /// #84: save this image as a char gen template (preset = which parts it carries)
    private func saveTemplate(_ preset: String) {
        guard let r = currentRow else { return }
        Task { @MainActor [weak self] in
            do {
                let d = try await Chargen.send("savetemplate_from_image", ["path": r.p, "preset": preset])
                let name = (d["name"] as? String) ?? ""
                self?.toast(name.isEmpty ? "Template saved" : "Template saved: " + name)
            } catch {
                self?.toast("Template not saved: " + error.localizedDescription)
            }
        }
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
        weak var hostRef: UIViewController?
        let sheet = GenSheet(rows: [r], pose: pose, v3: isV3, onClose: { hostRef?.dismiss(animated: true) }) { [weak self] msg in
            self?.toast(msg)
            self?.moreButton.menu = self?.buildMenu()   // shows the "Again" item right away
        }
        let host = UIHostingController(rootView: sheet)
        hostRef = host
        presentSheet(host, large: true)
    }

    /// Shares the original file under its real filename (a bare UIImage saved as IMG_xxxx, #78).
    private func shareImage() {
        guard let r = currentRow else { return }
        if playing { setPlaying(false) }
        toast("Preparing...")
        Task { @MainActor in
            var item: Any? = nil
            var fetched: Data? = nil
            if let u = API.urlItems("/img", [("p", r.p), ("dl", "1")]) {
                fetched = (try? await URLSession.shared.data(from: u))?.0
            }
            if let data = fetched, !data.isEmpty {
                let name = r.p.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? r.n
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("share", isDirectory: true)
                try? FileManager.default.removeItem(at: dir)   // only the app's own temp share folder
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let f = dir.appendingPathComponent(name.isEmpty ? "image.png" : name)
                if (try? data.write(to: f)) != nil { item = f }
            }
            if item == nil { item = self.currentPage?.currentImage }
            guard let it = item else { self.toast("Image not loaded yet"); return }
            let vc = UIActivityViewController(activityItems: [it], applicationActivities: nil)
            vc.popoverPresentationController?.sourceView = self.view
            vc.popoverPresentationController?.sourceRect = CGRect(x: self.view.bounds.midX, y: 60, width: 1, height: 1)
            self.present(vc, animated: true)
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
        // no pagerBusy here: UIKit can skip didFinishAnimating for a tiny cancelled swipe, which left
        // the flag stuck and edge taps dead; the swipe itself shows up as dragging / decelerating
        if playing { setPlaying(false) }   // the user took over
    }

    func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        pagerBusy = false
        if completed, let cur = currentPage {
            index = cur.index
            updateChrome()
        }
    }

    // MARK: filmstrip data source

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { rows.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "f", for: indexPath) as! FilmCell
        let r = rows[indexPath.item]
        cell.configure(url: API.url("/thumb", ["p": r.p]),
                       current: indexPath.item == index,
                       selected: selected.contains(indexPath.item),
                       starCount: RatingsStore.shared.star(r.p, fallback: r.stars),
                       color: filmColor(indexPath.item))
        return cell
    }

    /// Same color the grid draws as this tile's border (Settings > Grid borders): labels win over prompt bands.
    private func filmColor(_ i: Int) -> UIColor? {
        let mode = BorderPrefs.mode
        guard mode != "off", i < rows.count else { return nil }
        if (mode == "prompt" || mode == "both") && filmBands.count != rows.count {
            var out = [Int](repeating: 0, count: rows.count)
            var b = 0
            for k in rows.indices {
                if k > 0 && (rows[k].fz ?? rows[k].p) != (rows[k - 1].fz ?? rows[k - 1].p) { b ^= 1 }
                out[k] = b
            }
            filmBands = out
        }
        let labels = metaCache[rows[i].p]?.labels ?? rows[i].labels
        return BorderPrefs.color(labels: labels, band: i < filmBands.count ? filmBands[i] : nil,
                                 mode: mode, rules: BorderPrefs.rules)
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

        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        double.numberOfTapsRequired = 2
        double.delegate = self
        view.addGestureRecognizer(double)

        // one tap in the middle shows or hides the controls
        let single = UITapGestureRecognizer(target: self, action: #selector(centerTapped))
        single.delegate = self
        view.addGestureRecognizer(single)
        if ViewerGesture.doubleTap.action != .none { single.require(toFail: double) }

        if ViewerGesture.tripleTap.action != .none {
            let triple = UITapGestureRecognizer(target: self, action: #selector(tripleTapped))
            triple.numberOfTapsRequired = 3
            triple.delegate = self
            view.addGestureRecognizer(triple)
            double.require(toFail: triple)
            single.require(toFail: triple)
        }

        // one tap on the left or right edge steps to the previous or next image, with no wait
        if Prefs.viewerEdgeTap {
            let edge = UITapGestureRecognizer(target: self, action: #selector(edgeTapped(_:)))
            edge.delegate = self
            view.addGestureRecognizer(edge)
            edgeTap = edge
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

    @objc private func centerTapped() { setChrome(hidden: !chromeHidden) }

    @objc private func edgeTapped(_ g: UITapGestureRecognizer) {
        let next = g.location(in: view).x > view.bounds.midX ? index + 1 : index - 1
        guard next >= 0, next < rows.count else {
            if next >= rows.count { onNearEnd?() }   // the grid may still have pages to load
            toast(next < 0 ? "First image" : (moreAfter ? "Loading more..." : "Last image"))
            return
        }
        if playing { setPlaying(false) }
        goTo(next, animated: false)
    }

    /// The outer strips of the screen that step between images (off while zoomed in, or when turned off in Settings).
    private func inEdgeZone(_ touch: UITouch) -> Bool {
        guard edgeTap != nil, currentPage?.isZoomed != true else { return false }
        let x = touch.location(in: view).x
        let w = view.bounds.width
        return x < w * 0.22 || x > w * 0.78
    }

    @objc private func doubleTapped(_ g: UITapGestureRecognizer) {
        let a = ViewerGesture.doubleTap.action
        if a == .zoom, let page = currentPage {
            page.toggleZoom(at: g.location(in: page.view))     // #106: zoom where the finger was
        } else {
            perform(a)
        }
    }
    @objc private func tripleTapped() { perform(ViewerGesture.tripleTap.action) }
    @objc private func twoFingerTapped() { perform(ViewerGesture.twoFingerTap.action) }
    @objc private func longPressed(_ g: UILongPressGestureRecognizer) {
        if g.state == .began { perform(ViewerGesture.longPress.action) }
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        bumpChrome()
        // never steal touches meant for the bar buttons, the stars, the chips or the filmstrip
        var v: UIView? = touch.view
        while let cur = v {
            if cur is UIControl || cur === film || cur === starStack || cur === chipFlow || cur === labelFlow || cur === quickFlow { return false }
            v = cur.superview
        }
        // the edge strips belong to the edge tap; the one-finger tap gestures only work in the middle
        if g === edgeTap { return inEdgeZone(touch) }
        if let tap = g as? UITapGestureRecognizer, tap.numberOfTouchesRequired == 1, inEdgeZone(touch) { return false }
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

    private var pagerScroll: UIScrollView? {
        pager.view.subviews.compactMap { $0 as? UIScrollView }.first
    }

    /// Swipe up closes the viewer too (Settings > gestures > Swipe up = Close viewer, the default).
    private var upCloses: Bool { ViewerGesture.swipeUp.action == .close }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        guard !closing else { return }
        let t = g.translation(in: view)
        switch g.state {
        case .began:
            // a vertical swipe owns the gesture: the pager must not also slide to the next image
            pagerScroll?.isScrollEnabled = false
            peeked = false
        case .changed:
            if t.y >= 0 || upCloses {
                if !peeked && abs(t.y) > 12 { peeked = true; onPeekGrid?() }
                // HashPhotos-style: the image follows the finger and shrinks, the black fades so the
                // grid behind shows through (fullScreenCover has a clear background)
                let d = abs(t.y)
                let s = max(0.55, 1 - d / 900)
                view.transform = CGAffineTransform(translationX: t.x, y: t.y).scaledBy(x: s, y: s)
                view.backgroundColor = UIColor.black.withAlphaComponent(max(0, 1 - d / 350))
            } else {
                // up runs an action instead: a short rubber-band nudge, no fade
                view.transform = CGAffineTransform(translationX: 0, y: max(t.y * 0.25, -40))
            }
        case .ended, .cancelled, .failed:
            pagerScroll?.isScrollEnabled = true
            let v = g.velocity(in: view)
            let released = g.state == .ended
            let downClose = t.y > 100 || v.y > 800
            let upClose = upCloses && (t.y < -100 || v.y < -800)
            if released && (downClose || upClose) {
                closing = true
                setPlaying(false)
                let dir: CGFloat = upClose ? -1 : 1
                UIView.animate(withDuration: 0.22, delay: 0, options: .curveEaseOut, animations: {
                    self.view.transform = CGAffineTransform(translationX: t.x, y: dir * self.view.bounds.height * 0.6)
                        .scaledBy(x: 0.4, y: 0.4)
                    self.view.backgroundColor = .clear
                    self.view.alpha = 0
                }, completion: { _ in self.onClose?() })
            } else {
                let up = released && !upCloses && (t.y < -60 || v.y < -600)
                UIView.animate(withDuration: 0.2, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0) {
                    self.view.transform = .identity
                    self.view.backgroundColor = .black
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
