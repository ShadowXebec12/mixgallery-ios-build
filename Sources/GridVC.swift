import SwiftUI
import UIKit

/// Thumbnail tile shape: cropped square, cropped 2:3 portrait, or the whole image inside a 2:3 tile.
enum ThumbShape: String, CaseIterable, Identifiable {
    case square, tall, fit
    var id: String { rawValue }
    var title: String {
        switch self {
        case .square: return "Square (crop)"
        case .tall: return "Portrait 2:3 (crop)"
        case .fit: return "Full image (no crop)"
        }
    }
    var symbol: String {
        switch self {
        case .square: return "square"
        case .tall: return "rectangle.portrait"
        case .fit: return "rectangle.portrait.arrowtriangle.2.outward"
        }
    }
    var heightFactor: CGFloat { self == .square ? 1.0 : 1.5 }
}

// MARK: - SwiftUI wrapper

struct GridRepresentable: UIViewControllerRepresentable {
    let rows: [Row]
    let shape: ThumbShape
    let columns: Int
    let tileButtons: Bool
    let isV3: Bool
    let ratingsVersion: Int
    let selecting: Bool
    @Binding var selected: Set<Int>
    let onOpen: (Int) -> Void
    let onNearEnd: () -> Void
    /// Random access: the first and last row on screen, so the model fetches the pages around them.
    var onNeed: ((Int, Int) -> Void)? = nil
    let onBeginSelect: (Int) -> Void
    let onFavToggle: (Int) -> Void
    var onSwipeUp: (() -> Void)? = nil
    var onCopied: ((String) -> Void)? = nil
    var onTopChanged: ((String, Int) -> Void)? = nil
    /// Set once after the first page lands to jump back to where the user was.
    var restoreTo: String? = nil
    /// Row number of `restoreTo` when it was saved: used when that part of the album is not loaded yet.
    var restoreIndex: Int? = nil
    /// Prompt id / global results: a header above each album's run of images.
    var groupByAlbum: Bool = false
    /// Star count badge on every rated tile (Unlabeled albums), even with tile buttons off.
    var starBadges: Bool = false
    /// #87 grouped tags sort: every group header and size from the server (headers without rows)
    var groupList: [PGGroup]? = nil
    /// Long press menu entries the grid cannot run itself (fav, regen, ...): (id, index).
    var onMenuAction: ((String, Int) -> Void)? = nil
    /// After the viewer closes: bring this image into view once per new token.
    var revealPath: String? = nil
    var revealToken: Int = 0
    /// GridModel.rowsVersion: lets the grid skip its full pass over the rows when they did not change.
    var rowsVersion: Int? = nil
    /// GridModel.gridTotal: the grid lays out this many tiles at once; rows fill in as pages arrive.
    var total: Int? = nil
    /// GridModel.sparse: `rows` has a slot for every image, blank until its page is fetched.
    var sparse: Bool = false
    /// GridModel.thumbPath: the thumbnail of a slot whose row has not arrived yet (whole-album path list).
    var thumbPathAt: ((Int) -> String?)? = nil
    var pathsVersion: Int = 0
    var canPin: Bool = false
    /// #90: the Select button on a group header: every image of that group (flat row indexes)
    var onSelectGroup: ((Range<Int>) -> Void)? = nil

    func makeUIViewController(context: Context) -> GridVC {
        let vc = GridVC()
        vc.rows = rows
        vc.shape = shape
        vc.columns = min(max(columns, 1), 8)
        vc.tileButtons = tileButtons
        vc.isV3 = isV3
        return vc
    }

    func updateUIViewController(_ vc: GridVC, context: Context) {
        vc.onOpen = onOpen
        vc.onNearEnd = onNearEnd
        vc.onBeginSelect = onBeginSelect
        vc.onFavToggle = onFavToggle
        vc.onSelectionChanged = { s in self.selected = s }
        vc.onSwipeUp = onSwipeUp
        vc.onMenuAction = onMenuAction
        vc.onSelectGroup = onSelectGroup
        vc.onCopied = onCopied
        vc.onTopChanged = onTopChanged
        vc.onNeedMoreForRestore = onNearEnd
        vc.onNeed = onNeed
        vc.sparse = sparse
        vc.thumbPathAt = thumbPathAt
        if let r = restoreTo, vc.pendingRestore == nil, vc.restoreDone == false {
            vc.pendingRestore = r
            vc.pendingRestoreIndex = restoreIndex
        }
        vc.isV3 = isV3
        vc.groupByAlbum = groupByAlbum
        vc.starBadges = starBadges
        vc.canPin = canPin
        if vc.groupList != groupList { vc.groupList = groupList; vc.groupsDirty = true }
        vc.showCaptions = UserDefaults.standard.bool(forKey: "tileCaptions")
        vc.setMode(shape: shape, columns: columns, tileButtons: tileButtons, ratingsVersion: ratingsVersion,
                   selecting: selecting, selected: selected)
        vc.total = total ?? 0
        vc.apply(rows, version: rowsVersion)
        if pathsVersion != vc.pathsVersion {
            vc.pathsVersion = pathsVersion
            vc.pathsChanged()
        }
        if let p = revealPath, revealToken != vc.revealToken {
            vc.revealToken = revealToken
            DispatchQueue.main.async { vc.reveal(path: p) }
        }
    }
}

// MARK: - Cell

final class ThumbCell: UICollectionViewCell {
    private let iv = UIImageView()
    private let dim = UIView()
    private let check = UIImageView()
    private let heart = UIButton(type: .system)
    private let pick = UIButton(type: .system)
    private let stars = UILabel()
    private let noPose = UILabel()
    private let caption = UILabel()
    private let badge = UILabel()
    private var token: ThumbToken?
    /// GridVC.decorStamp when this tile was last decorated
    var stamp = -1
    private lazy var pinIcon: UIImageView = {
        let v = UIImageView(image: UIImage(systemName: "pin.fill"))
        v.tintColor = .systemOrange
        v.contentMode = .center
        v.backgroundColor = UIColor(white: 0, alpha: 0.6)
        v.layer.cornerRadius = 10
        v.clipsToBounds = true
        v.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)
        v.frame = CGRect(x: contentView.bounds.width - 24, y: contentView.bounds.height - 42, width: 20, height: 20)
        v.autoresizingMask = [.flexibleLeftMargin, .flexibleTopMargin]
        v.isAccessibilityElement = true
        v.accessibilityIdentifier = "tile-pin"
        contentView.addSubview(v)
        return v
    }()
    private var pinned = false

    /// #106: pinned to the top of this view
    func setPin(_ on: Bool) {
        guard on != pinned else { return }
        pinned = on
        pinIcon.isHidden = !on
    }

    private(set) var key = ""     // path of the thumbnail this tile shows ("" = none)
    var onHeart: (() -> Void)?
    var onPick: (() -> Void)?
    /// Tapping one of the copy chips, with the chip's id ("prompt", "mix", "body", ...).
    var onCopy: ((String) -> Void)?

    private let chips = UIStackView()
    private var chipIds: [String] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = UIColor(white: 0.13, alpha: 1)
        iv.clipsToBounds = true
        iv.frame = contentView.bounds
        iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(iv)

        dim.frame = contentView.bounds
        dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dim.backgroundColor = UIColor(white: 0, alpha: 0.35)
        dim.isUserInteractionEnabled = false
        dim.isHidden = true
        contentView.addSubview(dim)

        let cfg = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        check.image = UIImage(systemName: "checkmark.circle.fill", withConfiguration: cfg)
        check.tintColor = .systemBlue
        check.backgroundColor = UIColor(white: 1, alpha: 0.9)
        check.layer.cornerRadius = 11
        check.frame = CGRect(x: contentView.bounds.width - 30, y: 6, width: 24, height: 24)
        check.autoresizingMask = [.flexibleLeftMargin]
        check.isHidden = true
        contentView.addSubview(check)

        heart.frame = CGRect(x: 4, y: 4, width: 34, height: 34)
        heart.backgroundColor = UIColor(white: 0, alpha: 0.55)
        heart.layer.cornerRadius = 17
        heart.isHidden = true
        heart.accessibilityIdentifier = "tile-fav"
        heart.addTarget(self, action: #selector(heartTapped), for: .touchUpInside)
        contentView.addSubview(heart)

        pick.frame = CGRect(x: contentView.bounds.width - 38, y: 4, width: 34, height: 34)
        pick.autoresizingMask = [.flexibleLeftMargin]
        pick.backgroundColor = UIColor(white: 0, alpha: 0.35)
        pick.layer.cornerRadius = 17
        pick.tintColor = .white
        pick.isHidden = true
        pick.accessibilityIdentifier = "tile-select"
        pick.addTarget(self, action: #selector(pickTapped), for: .touchUpInside)
        contentView.addSubview(pick)

        stars.font = .systemFont(ofSize: 11, weight: .bold)
        stars.textColor = .systemYellow
        stars.backgroundColor = UIColor(white: 0, alpha: 0.7)
        stars.textAlignment = .center
        stars.layer.cornerRadius = 9
        stars.clipsToBounds = true
        stars.isHidden = true
        stars.frame = CGRect(x: 4, y: contentView.bounds.height - 24, width: 36, height: 18)
        stars.autoresizingMask = [.flexibleTopMargin]
        contentView.addSubview(stars)
        noPose.text = "no pose"
        noPose.font = .systemFont(ofSize: 10, weight: .bold)
        noPose.textColor = .white
        noPose.backgroundColor = UIColor.systemOrange.withAlphaComponent(0.85)
        noPose.textAlignment = .center
        noPose.layer.cornerRadius = 8
        noPose.clipsToBounds = true
        noPose.isHidden = true
        noPose.frame = CGRect(x: contentView.bounds.width - 52, y: contentView.bounds.height - 22, width: 48, height: 16)
        noPose.autoresizingMask = [.flexibleTopMargin, .flexibleLeftMargin]
        contentView.addSubview(noPose)

        // label caption strip at the bottom (View menu > Labels over images)
        caption.font = .systemFont(ofSize: 9, weight: .semibold)
        caption.textColor = .white
        caption.backgroundColor = UIColor(white: 0, alpha: 0.6)
        caption.lineBreakMode = .byTruncatingTail
        caption.numberOfLines = 3              // long names wrap onto more rows (HashPhotos style, #81)
        caption.isHidden = true
        caption.frame = CGRect(x: 0, y: contentView.bounds.height - 14, width: contentView.bounds.width, height: 14)
        contentView.addSubview(caption)

        // badges for labels the user gave one (e.g. "P"), top left
        badge.font = .systemFont(ofSize: 10, weight: .bold)
        badge.textColor = .black
        badge.backgroundColor = UIColor(white: 0.92, alpha: 0.9)
        badge.textAlignment = .center
        badge.layer.cornerRadius = 4
        badge.clipsToBounds = true
        badge.isHidden = true
        badge.accessibilityIdentifier = "tile-badge"
        contentView.addSubview(badge)

        // The web gallery's P / Mix / B / B+ / Act / F / M copy row. Off by default; which chips
        // appear and in what order comes from Settings > Order > Buttons over each image.
        chips.axis = .horizontal
        chips.spacing = 3
        chips.alignment = .center
        chips.isHidden = true
        chips.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(chips)
        NSLayoutConstraint.activate([
            chips.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            chips.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -4),
            chips.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -26),
            chips.heightAnchor.constraint(equalToConstant: 18),
        ])
    }

    /// Short face of each copy chip, matching the web gallery's labels.
    static let chipTitles: [String: String] = [
        "prompt": "P", "mix": "Mix", "body": "B", "bodyPose": "B+", "actual": "Act",
        "female": "F", "male": "M", "name": "N", "path": "Pa",
    ]

    private func rebuildChips(_ ids: [String]) {
        guard ids != chipIds else { return }
        chipIds = ids
        chips.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for id in ids {
            let b = UIButton(type: .system)
            b.setTitle(Self.chipTitles[id] ?? id, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 10, weight: .bold)
            b.tintColor = .white
            b.backgroundColor = UIColor(white: 0, alpha: 0.55)
            b.layer.cornerRadius = 5
            b.contentEdgeInsets = UIEdgeInsets(top: 1, left: 5, bottom: 1, right: 5)
            b.accessibilityIdentifier = "tile-copy-" + id
            b.addTarget(self, action: #selector(chipTapped(_:)), for: .touchUpInside)
            chips.addArrangedSubview(b)
        }
        chips.addArrangedSubview(UIView())   // soak up the slack so the chips stay left-aligned
    }

    @objc private func chipTapped(_ sender: UIButton) {
        guard let i = chips.arrangedSubviews.firstIndex(of: sender), i < chipIds.count else { return }
        onCopy?(chipIds[i])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        ImageLoader.shared.cancel(token)
        token = nil
        key = ""
        iv.image = nil
        accessibilityValue = "empty"     // UI tests: "thumb" once the tile shows its image
        onHeart = nil
        onPick = nil
        onCopy = nil
    }

    /// wd = WD tagger / filename guesses (#84): yellow text at the top, so they never look like DOpus labels
    private var captionTop = false
    func setCaption(_ text: String?, wd: Bool = false) {
        caption.text = text.map { " " + $0 }
        caption.isHidden = (text ?? "").isEmpty
        caption.textColor = wd ? UIColor(red: 1, green: 0.84, blue: 0.25, alpha: 1) : .white
        captionTop = wd
        layoutCaption()
    }

    func setBadges(_ texts: [String], color: (bg: UIColor, fg: UIColor)? = nil) {
        badge.backgroundColor = color?.bg ?? UIColor(white: 0.92, alpha: 0.9)
        badge.textColor = color?.fg ?? .black
        let t = texts.reduce(into: [String]()) { a, x in if !a.contains(x) { a.append(x) } }.joined(separator: " ")
        badge.text = t
        badge.isHidden = t.isEmpty
        if !t.isEmpty {
            let w = max(16, (t as NSString).size(withAttributes: [.font: badge.font!]).width + 8)
            badge.frame = CGRect(x: 4, y: 4, width: w, height: 16)
        }
    }

    /// caption height follows its text: 1 to 3 rows at the bottom of the tile
    private func layoutCaption() {
        stars.frame.origin.y = contentView.bounds.height - 24
        guard !caption.isHidden else { return }
        let w = contentView.bounds.width
        let h = min(caption.sizeThatFits(CGSize(width: w, height: 60)).height + 2, 40)
        caption.frame = CGRect(x: 0, y: captionTop ? 0 : contentView.bounds.height - h, width: w, height: h)
        if !captionTop { stars.frame.origin.y = contentView.bounds.height - h - 20 }   // #99: star sits above a bottom caption
        if captionTop && !badge.isHidden { badge.frame.origin.y = h + 2 }   // badge sits under a top caption
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutCaption()
    }

    func setBorder(_ c: UIColor?, width: CGFloat) {
        contentView.layer.borderColor = c?.cgColor
        contentView.layer.borderWidth = c == nil ? 0 : width
    }

    /// orange "no pose" tag: this mix image is not in any pose dir
    func setNoPose(_ on: Bool) { noPose.isHidden = !on }

    /// A tile whose row has not arrived yet: plain dark square, nothing left over from the cell's last use.
    /// `keep`: the thumbnail this tile is about to show anyway (path list), so it is not cleared and reloaded.
    func blank(keep: String? = nil) {
        if keep == nil || keep != key {
            ImageLoader.shared.cancel(token)
            token = nil
            key = ""
            iv.image = nil
            accessibilityValue = "empty"
        }
        decorate(selected: false, buttons: false, fav: false, starCount: 0)
        setNoPose(false)
        setCaption(nil)
        setBorder(nil, width: 0)
    }

    @objc private func heartTapped() { onHeart?() }
    @objc private func pickTapped() { onPick?() }

    func configure(path: String, fit: Bool) {
        iv.contentMode = fit ? .scaleAspectFit : .scaleAspectFill
        // shown or still loading: leave it alone (it used to cancel and ask again on every page of rows)
        if key == path, iv.image != nil || token != nil { return }
        key = path
        thumbTries = 0
        ImageLoader.shared.cancel(token)
        token = nil
        loadThumb(path)
    }

    private var thumbTries = 0

    /// A thumb that failed (server busy, Wi-Fi drop) is asked for again after 1, 2, 4, 8, 15, 15 s while the
    /// tile still shows this image. It used to stay blank until you scrolled it away and back.
    private func loadThumb(_ path: String) {
        token = ImageLoader.shared.thumb(path) { [weak self] img in
            guard let self = self, self.key == path else { return }
            self.token = nil
            self.iv.image = img
            self.accessibilityValue = img == nil ? "empty" : "thumb"
            guard img == nil, self.thumbTries < 6 else { return }
            let wait = min(15, pow(2, Double(self.thumbTries)))
            self.thumbTries += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self = self, self.key == path, self.iv.image == nil, self.token == nil else { return }
                self.loadThumb(path)
            }
        }
    }

    /// Coming on screen without its image and with nothing loading: ask again.
    func reloadIfEmpty() {
        guard !key.isEmpty, iv.image == nil, token == nil else { return }
        thumbTries = 0
        loadThumb(key)
    }

    /// Selection state plus the optional per-image buttons. `shown` is the user's visible-button
    /// list, so each one can be switched off on its own.
    func decorate(selected: Bool, buttons: Bool, fav: Bool, starCount: Int, shown: Set<String> = [],
                  starBadge: Bool = false) {
        let on = { (id: String) in buttons && shown.contains(id) }
        dim.isHidden = !selected
        check.isHidden = !selected || on("select")
        heart.isHidden = !on("fav")
        pick.isHidden = !on("select")
        stars.isHidden = !(on("stars") || starBadge) || starCount <= 0
        stars.text = "★ \(starCount)"
        let copyIds = ThumbCell.chipTitles.keys
        let wanted = buttons ? chipOrder.filter { shown.contains($0) && copyIds.contains($0) } : []
        rebuildChips(wanted)
        chips.isHidden = wanted.isEmpty
        if buttons {
            let cfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            heart.setImage(UIImage(systemName: fav ? "heart.fill" : "heart", withConfiguration: cfg), for: .normal)
            heart.tintColor = fav ? .systemPink : .white
            heart.accessibilityValue = fav ? "on" : "off"
            let pcfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
            pick.setImage(UIImage(systemName: selected ? "checkmark.circle.fill" : "circle", withConfiguration: pcfg), for: .normal)
            pick.tintColor = selected ? .systemBlue : .white
            pick.accessibilityValue = selected ? "on" : "off"
            stars.text = "★ \(starCount)"
        }
    }

    /// Set by the controller from the saved order before each decorate().
    var chipOrder: [String] = []
}

// MARK: - Grid controller

final class GridVC: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var rows: [Row] = []
    var shape: ThumbShape = .tall
    var columns = 3
    var tileButtons = false
    var isV3 = false
    var selecting = false
    var selected: Set<Int> = []
    var onOpen: ((Int) -> Void)?
    var onNearEnd: (() -> Void)?
    var onBeginSelect: ((Int) -> Void)?
    var onMenuAction: ((String, Int) -> Void)?
    var onSelectGroup: ((Range<Int>) -> Void)?
    var revealToken = 0
    var onFavToggle: ((Int) -> Void)?
    var onSelectionChanged: ((Set<Int>) -> Void)?
    var onSwipeUp: (() -> Void)?
    var onCopied: ((String) -> Void)?
    /// Path of the image at the top of the grid, reported when scrolling stops.
    var onTopChanged: ((String, Int) -> Void)?
    var onNeed: ((Int, Int) -> Void)?
    /// `rows` has one slot per image of the album; a slot whose page is not fetched yet is a blank row.
    var sparse = false
    /// Image to scroll back to once it shows up in a loaded page (set on restore).
    var pendingRestore: String?
    var pendingRestoreIndex: Int?
    private(set) var restoreDone = false
    var groupByAlbum = false
    var starBadges = false

    // sections: one per album run when groupByAlbum, else a single section
    private var starts: [Int] = [0]
    private var titles: [String] = [""]

    // #87: collapsible group headers. A group is collapsed when it differs from the default
    // (Collapse all / Expand all set the default and clear the single toggles), so groups that
    // arrive with later pages follow the last "all" choice.
    private var collapseDefault = false
    private var toggledGroups: Set<String> = []

    private func isCollapsed(_ s: Int) -> Bool {
        groupByAlbum && s < titles.count && (collapseDefault != toggledGroups.contains(titles[s]))
    }

    /// Images in a section, collapsed or not.
    private func fullCount(_ s: Int) -> Int {
        guard s < starts.count else { return 0 }
        return (s + 1 < starts.count ? starts[s + 1] : itemTotal) - starts[s]
    }

    /// Section of a flat row index.
    private func section(of i: Int) -> Int {
        var lo = 0, hi = starts.count - 1
        while lo < hi { let m = (lo + hi + 1) / 2; if starts[m] <= i { lo = m } else { hi = m - 1 } }
        return lo
    }

    var groupList: [PGGroup]?
    var groupsDirty = false
    /// Sections come from the server's group list (not from the rows), so blank slots are fine.
    private var fixedSections: Bool { groupByAlbum && sparse && !(groupList ?? []).isEmpty }

    private func rebuildSections() {
        starts = [0]; titles = [""]
        if fixedSections, let gl = groupList {
            // #87: one section per server group, sized by its count (clamped to the slots we have)
            var s: [Int] = [], t: [String] = [], at = 0
            for g in gl where g.count > 0 && at < itemTotal {
                s.append(at); t.append(g.name); at += g.count
            }
            if !s.isEmpty { starts = s; titles = t }
            return
        }
        guard groupByAlbum, !rows.isEmpty else { return }
        titles = [rows[0].album ?? ""]
        for i in 1..<rows.count where (rows[i].album ?? "") != (rows[i - 1].album ?? "") {
            starts.append(i); titles.append(rows[i].album ?? "")
        }
    }

    /// Row `i` exists and is loaded (not a blank slot).
    private func has(_ i: Int) -> Bool { i >= 0 && i < rows.count && !rows[i].isBlank }

    private func flat(_ p: IndexPath) -> Int { (p.section < starts.count ? starts[p.section] : 0) + p.item }

    private func ip(_ i: Int) -> IndexPath {
        var lo = 0, hi = starts.count - 1
        while lo < hi { let m = (lo + hi + 1) / 2; if starts[m] <= i { lo = m } else { hi = m - 1 } }
        return IndexPath(item: i - starts[lo], section: lo)
    }

    // border colors (Settings > Grid borders): cached prefs + one prompt band per row
    private var bands: [Int] = []
    private var borderMode = BorderPrefs.mode
    private var borderRules = BorderPrefs.rules
    private var borderWidth = BorderPrefs.thickness
    private var borderObs: NSObjectProtocol?
    var showCaptions = false

    deinit { if let o = borderObs { NotificationCenter.default.removeObserver(o) } }

    private func refreshBorderPrefs() {
        borderMode = BorderPrefs.mode
        borderRules = BorderPrefs.rules
        borderWidth = BorderPrefs.thickness
    }

    /// Alternate 0/1 every time the prompt id changes, so runs of the same prompt share a color.
    private func computeBands() {
        guard borderMode == "prompt" || borderMode == "both" else { bands = []; return }
        var out = [Int](repeating: 0, count: rows.count)
        var b = 0
        for i in rows.indices {
            if i > 0 && (rows[i].fz ?? rows[i].p) != (rows[i - 1].fz ?? rows[i - 1].p) { b ^= 1 }
            out[i] = b
        }
        bands = out
    }

    /// Tiles laid out. With a known album total (and no album headers) that is the whole album from the
    /// first page on, so the scroll bar spans it and you never run into the end of the loaded rows.
    var total = 0
    private var itemTotal: Int { groupByAlbum ? rows.count : max(rows.count, total) }

    private func count(_ s: Int) -> Int { isCollapsed(s) ? 0 : fullCount(s) }

    private var cv: UICollectionView!
    private let layout = UICollectionViewFlowLayout()
    private var probe: ScrollProbe?
    private var lastWidth: CGFloat = 0
    private var lastRatings = -1
    private let gap: CGFloat = 2

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        layout.minimumInteritemSpacing = gap
        layout.minimumLineSpacing = gap
        cv = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        if ScrollProbe.on { probe = ScrollProbe(cv) }      // simulator speed test only
        cv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cv.backgroundColor = .black
        cv.alwaysBounceVertical = true
        cv.dataSource = self
        cv.delegate = self
        cv.register(ThumbCell.self, forCellWithReuseIdentifier: "c")
        cv.register(AlbumHeader.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                    withReuseIdentifier: "h")
        // #87: the group you are scrolling through keeps its header (and collapse / expand) on screen
        layout.sectionHeadersPinToVisibleBounds = true
        refreshTileButtonPrefs()
        borderObs = NotificationCenter.default.addObserver(forName: .borderPrefsChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.refreshBorderPrefs()
            self.computeBands()
            for case let cell as ThumbCell in self.cv.visibleCells {
                if let p = self.cv.indexPath(for: cell) { self.decorate(cell, self.flat(p)) }
            }
        }
        cv.accessibilityIdentifier = "grid"
        view.addSubview(cv)
        cv.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:))))

        // Swipe up opens the filter sheet. A plain swipe-up anywhere would fight the grid's own
        // vertical scrolling, so this one only counts when it starts in the bottom strip of the
        // screen, the way a sheet is pulled up from the edge.
        let up = UISwipeGestureRecognizer(target: self, action: #selector(swipedUp(_:)))
        up.direction = .up
        up.delegate = self
        view.addGestureRecognizer(up)
        swipeUpRecognizer = up

        // Photos-style range select: a sideways drag that starts on an image selects (and turns
        // selection mode on when it is off), a vertical drag still scrolls. Dragging back unselects;
        // starting on a selected image unselects. The grid's own scroll waits for this one to decide,
        // so a sideways start never turns into a scroll first.
        let pan = UIPanGestureRecognizer(target: self, action: #selector(rangePan(_:)))
        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        cv.addGestureRecognizer(pan)
        cv.panGestureRecognizer.require(toFail: pan)
        rangeRecognizer = pan
        setupJumpButtons()
    }

    // MARK: HashPhotos-style jump button (#96, matched to the HashPhotos screen recording): ONE small
    // arrow at the bottom right, only while scrolling. It points the way you scroll (down = jump to
    // the end, up = jump to the top) and fades ~1.5 s after scrolling stops.

    private let jumpBtn = UIButton(type: .system)
    private var jumpDown = true
    private var jumpHide: DispatchWorkItem?
    private var jumpTapWhileMoving = false
    private var dragStartY: CGFloat = 0
    /// true once this scroll has gone about a screen (or is a fast fling); small drags never show it
    private var longScroll = false

    func scrollViewWillBeginDragging(_ sv: UIScrollView) {
        dragStartY = sv.contentOffset.y
        longScroll = false
    }

    private func setupJumpButtons() {
        let b = jumpBtn
        b.tintColor = .white
        b.layer.shadowColor = UIColor.black.cgColor
        b.layer.shadowOpacity = 0.9
        b.layer.shadowRadius = 3
        b.layer.shadowOffset = .zero
        b.widthAnchor.constraint(equalToConstant: 44).isActive = true
        b.heightAnchor.constraint(equalToConstant: 44).isActive = true
        // a touch that only stops a moving grid never jumps; only a tap on a still grid does
        b.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            self.jumpTapWhileMoving = self.cv.isDragging || self.cv.isDecelerating
                || CACurrentMediaTime() - self.lastScrollT < 0.2
        }, for: .touchDown)
        b.addAction(UIAction { [weak self] _ in
            guard let self = self, !self.jumpTapWhileMoving else { return }
            self.jump(top: !self.jumpDown)
        }, for: .touchUpInside)
        setJumpDirection(down: true)
        b.alpha = 0
        b.isUserInteractionEnabled = false
        b.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(b)
        NSLayoutConstraint.activate([
            b.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -2),
            b.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -60),   // above the count / selection pill
        ])
    }

    private func setJumpDirection(down: Bool) {
        guard down != jumpDown || jumpBtn.image(for: .normal) == nil else { return }
        jumpDown = down
        jumpBtn.setImage(UIImage(systemName: down ? "arrow.down.to.line" : "arrow.up.to.line",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)), for: .normal)
        jumpBtn.accessibilityIdentifier = down ? "grid-jump-end" : "grid-jump-top"
    }

    private func showJumpButtons() {
        jumpHide?.cancel()
        setJumpDirection(down: scrollingDown)
        jumpBtn.isUserInteractionEnabled = true
        if jumpBtn.alpha < 1 { UIView.animate(withDuration: 0.15) { self.jumpBtn.alpha = 1 } }
        let w = DispatchWorkItem { [weak self] in
            self?.jumpBtn.isUserInteractionEnabled = false
            UIView.animate(withDuration: 0.35) { self?.jumpBtn.alpha = 0 }
        }
        jumpHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    /// Top = first image; End = last loaded image (the next page loads from there as usual).
    private func jump(top: Bool) {
        guard !rows.isEmpty else { return }
        cv.layoutIfNeeded()
        let y = top ? -cv.adjustedContentInset.top
            : max(-cv.adjustedContentInset.top, cv.contentSize.height - cv.bounds.height + cv.adjustedContentInset.bottom)
        cv.setContentOffset(CGPoint(x: 0, y: y), animated: false)   // works with collapsed groups too
        showJumpButtons()
        loadIfNearBottom()
        cv.layoutIfNeeded()
        reportTop()          // #87: a jump is a new spot to come back to, like a scroll that stopped
    }

    // MARK: drag range select

    private weak var rangeRecognizer: UIPanGestureRecognizer?
    private var rangeAnchor: Int?
    private var rangeLast: Int?
    private var rangeDeselect = false
    private var rangeBase: Set<Int> = []
    private var rangeLink: CADisplayLink?
    private var rangeSpeed: CGFloat = 0
    private var rangePoint: CGPoint = .zero
    private let haptic = UISelectionFeedbackGenerator()

    private func index(at pt: CGPoint) -> Int? {
        guard let p = cv.indexPathForItem(at: pt) else { return nil }
        let i = flat(p)
        return has(i) ? i : nil
    }

    @objc private func rangePan(_ g: UIPanGestureRecognizer) {
        let pt = g.location(in: cv)
        switch g.state {
        case .began:
            guard let i = index(at: pt) else { return }
            if !selecting {
                // start selecting from this one image, like Photos / Immich
                selecting = true
                selected = []
                onBeginSelect?(i)
            }
            rangeAnchor = i
            rangeLast = nil
            rangeDeselect = selected.contains(i)
            rangeBase = selected
            cv.isScrollEnabled = false        // the finger selects; only the edge auto-scroll moves the grid
            haptic.prepare()
            rangeMoved(to: pt)
        case .changed:
            rangePoint = g.location(in: view)
            rangeMoved(to: pt)
            updateRangeScroll()
        default:
            rangeAnchor = nil
            rangeLast = nil
            cv.isScrollEnabled = true
            stopRangeScroll()
        }
    }

    private func rangeMoved(to pt: CGPoint) {
        guard let a = rangeAnchor, let i = index(at: pt), i != rangeLast else { return }
        rangeLast = i
        // #87: images inside a collapsed group are not on screen: a drag across its header skips them
        let span = Set((min(a, i)...max(a, i)).filter { !isCollapsed(section(of: $0)) })
        let next = rangeDeselect ? rangeBase.subtracting(span) : rangeBase.union(span)
        guard next != selected else { return }
        let changed = next.symmetricDifference(selected)
        selected = next
        for j in changed {
            if let cell = cv.cellForItem(at: ip(j)) as? ThumbCell { decorate(cell, j) }
        }
        haptic.selectionChanged()
        onSelectionChanged?(selected)
    }

    /// Finger near the top / bottom edge: scroll that way (faster nearer the edge); new pages load
    /// through willDisplay as usual.
    private func updateRangeScroll() {
        let zone: CGFloat = 70
        let y = rangePoint.y, h = view.bounds.height
        if y < zone { rangeSpeed = -(zone - y) / zone * 18 }
        else if y > h - zone { rangeSpeed = (y - (h - zone)) / zone * 18 }
        else { rangeSpeed = 0 }
        if rangeSpeed == 0 { stopRangeScroll(); return }
        if rangeLink == nil {
            let l = CADisplayLink(target: self, selector: #selector(rangeTick))
            l.add(to: .main, forMode: .common)
            rangeLink = l
        }
    }

    @objc private func rangeTick() {
        guard rangeAnchor != nil, rangeSpeed != 0 else { stopRangeScroll(); return }
        let maxY = max(0, cv.contentSize.height - cv.bounds.height + cv.adjustedContentInset.bottom)
        let minY = -cv.adjustedContentInset.top
        let ny = min(maxY, max(minY, cv.contentOffset.y + rangeSpeed))
        if ny == cv.contentOffset.y { return }
        cv.contentOffset.y = ny
        rangeMoved(to: view.convert(rangePoint, to: cv))
    }

    private func stopRangeScroll() {
        rangeLink?.invalidate()
        rangeLink = nil
        rangeSpeed = 0
    }

    private weak var swipeUpRecognizer: UISwipeGestureRecognizer?
    /// Height of the bottom strip a filter swipe must start in.
    private let swipeUpZone: CGFloat = 80

    @objc private func swipedUp(_ g: UISwipeGestureRecognizer) {
        guard g.state == .ended, !selecting else { return }
        onSwipeUp?()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if abs(view.bounds.width - lastWidth) > 0.5 {
            lastWidth = view.bounds.width
            layout.invalidateLayout()
        }
    }

    /// Called from SwiftUI on every update.
    func setMode(shape newShape: ThumbShape, columns newColumns: Int, tileButtons newButtons: Bool,
                 ratingsVersion: Int, selecting newSelecting: Bool, selected newSelected: Set<Int>) {
        let cols = min(max(newColumns, 1), 8)
        let relayout = newShape != shape || cols != columns
        let redecorate = newButtons != tileButtons || newSelecting != selecting || newSelected != selected
            || ratingsVersion != lastRatings
        shape = newShape
        columns = cols
        tileButtons = newButtons
        selecting = newSelecting
        selected = newSelected
        lastRatings = ratingsVersion
        let before = tileShown, beforeBadges = badges
        refreshTileButtonPrefs()
        let prefsChanged = before != tileShown || beforeBadges != badges
        guard isViewLoaded else { return }
        // the selection bar sits over the bottom of the grid: leave room so the last rows can scroll above it (#81)
        let inset: CGFloat = selecting ? 150 : 0
        if cv.contentInset.bottom != inset {
            cv.contentInset.bottom = inset
            cv.verticalScrollIndicatorInsets.bottom = inset
        }
        if relayout {
            layout.invalidateLayout()
            cv.reloadData()
        } else if redecorate || prefsChanged {
            for case let cell as ThumbCell in cv.visibleCells {
                if let p = cv.indexPath(for: cell) { decorate(cell, flat(p)) }
            }
        }
    }

    private var appliedVersion: Int?
    private var appliedGroup = false
    private var appliedItems = 0

    /// Called on every SwiftUI update (toasts, selection, ratings...). With a version from the model,
    /// an update that did not touch the rows returns at once instead of comparing every row again.
    func apply(_ new: [Row], version: Int? = nil) {
        let regroup = groupByAlbum != appliedGroup || groupsDirty
        groupsDirty = false
        let items = groupByAlbum ? new.count : max(new.count, total)
        if let v = version, v == appliedVersion, !regroup, new.count == rows.count, items == appliedItems { return }
        let oldRows = rows
        let old = oldRows.count
        rows = new
        decorStamp &+= 1
        rebuildSections()
        computeBands()
        guard isViewLoaded else { return }
        appliedVersion = version
        appliedGroup = groupByAlbum
        let oldItems = appliedItems
        appliedItems = items
        // only insert when the new list is the old one plus more at the end; any other change
        // (re-sort, replaced first page, same count but different images) needs a full reload,
        // or cells keep showing the old images and look like repeats (#6)
        let isAppend = !groupByAlbum && old > 0 && new.count > old
            && new[0].p == oldRows[0].p && new[old - 1].p == oldRows[old - 1].p
        if sparse && !regroup && (!groupByAlbum || fixedSections) && old > 0 && items == oldItems && new.count == old {
            // every slot is already laid out: a page landed (or the order changed), so only the
            // tiles on screen need a look. No reloadData, the grid does not flash or jump.
            // #84: only a real re-sort goes back to the top (the old first image is still in the
            // list, somewhere else). A removed first image is not a re-sort.
            let reordered = !oldRows[0].isBlank && new[0].p != oldRows[0].p
                && new.contains(where: { $0.p == oldRows[0].p })
            for case let cell as ThumbCell in cv.visibleCells {
                guard let p = cv.indexPath(for: cell) else { continue }
                let i = flat(p)
                if has(i) { fill(cell, i) } else { fillBlank(cell, i) }
            }
            if reordered { cv.setContentOffset(CGPoint(x: 0, y: -cv.adjustedContentInset.top), animated: false) }
        } else if isAppend && items == oldItems {
            // the whole album is already laid out: give the blank tiles on screen their image
            for case let cell as ThumbCell in cv.visibleCells {
                guard let p = cv.indexPath(for: cell) else { continue }
                let i = flat(p)
                if i >= old && i < new.count { fill(cell, i) }
            }
        } else if isAppend && oldItems == old && items == new.count {
            let paths = (old..<new.count).map { IndexPath(item: $0, section: 0) }
            cv.performBatchUpdates({ self.cv.insertItems(at: paths) }, completion: nil)
        } else if regroup || items != oldItems || new.count != old || old == 0
                    || zip(new, oldRows).contains(where: { $0.p != $1.p }) {
            // #84: images left the view (labeled + hidden): keep the tile you were looking at in the
            // same spot on screen instead of letting everything above it pull the grid up
            let anchor = (!regroup && old > 0 && new.count < old) ? scrollAnchor(oldRows) : nil
            cv.reloadData()
            if let (path, dy) = anchor, let ni = new.firstIndex(where: { $0.p == path }) {
                cv.layoutIfNeeded()
                if let a = cv.layoutAttributesForItem(at: ip(ni)) {
                    let maxY = max(-cv.adjustedContentInset.top,
                                   cv.contentSize.height - cv.bounds.height + cv.adjustedContentInset.bottom)
                    let y = min(maxY, max(-cv.adjustedContentInset.top, a.frame.minY - dy))
                    cv.setContentOffset(CGPoint(x: 0, y: y), animated: false)
                }
            }
        } else {
            // #107: same images, only their labels / stars changed. Grouped views (mix and prompt chips) had
            // no redraw for that, so a label set in the single viewer never showed on their tiles.
            for case let cell as ThumbCell in cv.visibleCells {
                if let p = cv.indexPath(for: cell) { decorate(cell, flat(p)) }
            }
        }
        tryRestore()
        lastLookFirst = -1
        DispatchQueue.main.async { [weak self] in self?.updateLookahead(force: true) }
    }

    /// The top-most visible loaded tile that is still in a row list, and how far it sits below the
    /// top of the screen (for keeping it in place across a reload).
    private func scrollAnchor(_ list: [Row]) -> (String, CGFloat)? {
        let top = cv.contentOffset.y
        let vis = cv.indexPathsForVisibleItems.sorted { ($0.section, $0.item) < ($1.section, $1.item) }
        for p in vis {
            let i = flat(p)
            guard i >= 0, i < list.count, !list[i].isBlank, list[i].p != "",
                  let a = cv.layoutAttributesForItem(at: p), a.frame.minY >= top - a.frame.height / 2 else { continue }
            if rows.contains(where: { $0.p == list[i].p }) { return (list[i].p, a.frame.minY - top) }
        }
        return nil
    }

    /// After every page, see whether the image the user was last looking at has arrived. If the
    /// grid runs out of pages first, `onNeedMoreForRestore` asks for one more, up to a cap.
    var onNeedMoreForRestore: (() -> Void)?
    private var restoreTries = 0

    private func tryRestore() {
        // #87: nothing to restore into before the first page is in (it used to give up right here,
        // so a reopened album started at the top)
        if pendingRestore == nil && !restoreDone && cv.accessibilityValue == nil && !rows.isEmpty {
            cv.accessibilityValue = "restore: no saved spot"      // UI tests: tells "not saved" from "not restored"
        }
        guard let want = pendingRestore, !restoreDone, !rows.isEmpty, itemTotal > 0 else { return }
        if scrollTo(path: want) {
            pendingRestore = nil
            restoreDone = true
            if let i = rows.firstIndex(where: { $0.p == want }) { cv.accessibilityValue = "top \(i)" }
            return
        }
        if sparse {
            // not in a loaded page: go to the row number it had; its page loads once it is on screen
            if let i = pendingRestoreIndex, i > 0, i < itemTotal {
                cv.layoutIfNeeded()
                let target = ip(i)
                if target.section < cv.numberOfSections, target.item < cv.numberOfItems(inSection: target.section) {
                    cv.scrollToItem(at: target, at: .top, animated: false)
                    cv.accessibilityValue = "top \(i)"
                }
            }
            pendingRestore = nil
            restoreDone = true
            return
        }
        restoreTries += 1
        // #87: grouped views (tags sort) load page by page: keep going until the saved row number's
        // page is in (plus a few, rows move a little), not just 8 pages
        let cap = max(8, (pendingRestoreIndex ?? 0) / 200 + 4)
        if restoreTries > cap {        // past that, just stay at the top
            pendingRestore = nil
            restoreDone = true
            return
        }
        onNeedMoreForRestore?()
    }

    /// Bumped on every change of the rows; a tile decorated before that is decorated again when it appears.
    private var decorStamp = 0
    /// #106: this view can pin images to its top
    var canPin = false

    private func decorate(_ cell: ThumbCell, _ i: Int) {
        guard has(i) else { return }
        let r = rows[i]
        cell.stamp = decorStamp
        cell.setPin(r.pin)
        cell.chipOrder = tileOrder
        cell.decorate(selected: selected.contains(i),
                      buttons: tileButtons,
                      fav: RatingsStore.shared.isFav(r.p, v3: isV3),
                      starCount: RatingsStore.shared.star(r.p, fallback: r.stars),
                      shown: tileShown, starBadge: starBadges)
        cell.setNoPose(r.nopose)
        // labels never show together with the tile buttons (they would overlap). Only Pose /
        // Secondary pose / Framing labels are names (#81); others with a badge show as that badge
        // #87: Unlabeled rows carry their style labels etc. in `rl` (`labels` = pose labels / WD guess)
        let badged = r.badgeLabels.filter { badges[$0.lowercased()] != nil }
        cell.setBadges(badged.compactMap { badges[$0.lowercased()] },
                       color: badged.first.map { Prefs.badgeColor($0) })
        cell.setCaption(showCaptions && !tileButtons
                        ? (r.wd ? r.labels : Self.captionLabels(r.labels)).joined(separator: ", ") : nil,
                        wd: r.wd)
        cell.setBorder(borderMode == "off" ? nil
                       : BorderPrefs.color(labels: r.labels, band: i < bands.count ? bands[i] : nil,
                                           mode: borderMode, rules: borderRules),
                       width: borderWidth)
    }

    /// label -> badge text (Prefs.labelBadges), refreshed with the tile prefs
    private var badges: [String: String] = [:]

    /// The label groups whose labels are shown as names over tiles.
    @MainActor
    static func captionLabels(_ labels: [String]) -> [String] {
        let g = LabelGroups.shared
        let keep = labels.filter { l in
            guard let grp = g.group(of: l) else { return false }
            return ["Pose", "Secondary pose", "Framing"].contains { grp == $0 || grp.hasPrefix($0 + " / ") }
        }
        return keep.sorted { (g.chipRank($0) ?? 99_999) < (g.chipRank($1) ?? 99_999) }
    }

    /// Cached once per apply(), not read from UserDefaults for every cell.
    private var tileOrder: [String] = []
    private var tileShown: Set<String> = []

    /// Copy chip over a tile: the fields on the row are instant, the prompt sections need one
    /// fetch for that image (the same /prompt call the prompt sheet makes).
    private func copyField(_ id: String, at i: Int) {
        guard has(i) else { return }
        let r = rows[i]
        switch id {
        case "name": Clip.copy(r.n); onCopied?("Copied filename"); return
        case "path": Clip.copy(r.p); onCopied?("Copied path"); return
        case "mix":
            if let m = r.mid, !m.isEmpty { Clip.copy(m); onCopied?("Copied mix id") }
            else { onCopied?("No mix id") }
            return
        default: break
        }
        let v3 = isV3
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            guard let sent = try? await API.promptJSON(r.p, v3: v3) else {
                self.onCopied?("Could not read the prompt"); return
            }
            let info = (sent["edited"] as? [String: Any]) ?? sent      // an edited prompt is what gets copied
            let secs = (info["sections"] as? [String: Any]) ?? [:]
            func text(_ v: Any?) -> String {
                if let s = v as? String { return s }
                if let d = v as? [String: Any] { return (d["text"] as? String) ?? "" }
                if let a = v as? [Any] { return a.map { text($0) }.filter { !$0.isEmpty }.joined(separator: ", ") }
                return ""
            }
            func box(_ n: Int) -> String {
                guard let boxes = secs["char_boxes"] as? [[String: Any]], n < boxes.count else { return "" }
                return (boxes[n]["text"] as? String) ?? ""
            }
            let value: String
            let what: String
            switch id {
            case "prompt":   value = text(info["prompt"]);        what = "prompt"
            case "body":     value = text(secs["body"]);          what = "body"
            case "bodyPose": value = [text(secs["body"]), text(secs["pose"])]
                                       .filter { !$0.isEmpty }.joined(separator: ", ")
                             what = "body and pose"
            case "actual":   value = text(secs["actual"]);        what = "actual prompt"
            case "female":   value = box(0);                      what = "female box"
            case "male":     value = box(1);                      what = "male box"
            default:         value = "";                          what = id
            }
            if value.isEmpty { self.onCopied?("No " + what) }
            else { Clip.copy(value); self.onCopied?("Copied " + what) }
        }
    }

    func refreshTileButtonPrefs() {
        tileOrder = OrderList.tileButtons.current
        tileShown = Set(OrderList.tileButtons.visible)
        badges = Prefs.labelBadges
    }

    private func toggleSelection(_ i: Int) {
        if selected.contains(i) { selected.remove(i) } else { selected.insert(i) }
        if let cell = cv.cellForItem(at: ip(i)) as? ThumbCell { decorate(cell, i) }
        onSelectionChanged?(selected)
    }

    // MARK: restoring the scroll position

    /// Scroll so that this image sits at the top. Returns false when it is not loaded yet, so the
    /// caller can fetch another page and try again.
    @discardableResult
    func scrollTo(path: String) -> Bool {
        guard isViewLoaded, let i = rows.firstIndex(where: { $0.p == path }) else { return false }
        cv.layoutIfNeeded()
        let target = ip(i)
        guard target.section < cv.numberOfSections, target.item < cv.numberOfItems(inSection: target.section) else { return false }
        cv.scrollToItem(at: target, at: .top, animated: false)
        return true
    }

    /// Viewer closed on this image: Photos-style, move the grid as little as possible. Already fully on
    /// screen = no scroll at all; above or below = scroll just enough to bring it to that edge.
    func reveal(path: String) {
        guard isViewLoaded, let i = rows.firstIndex(where: { $0.p == path }) else { return }
        cv.layoutIfNeeded()
        let target = ip(i)
        guard target.section < cv.numberOfSections, target.item < cv.numberOfItems(inSection: target.section),
              let f = cv.layoutAttributesForItem(at: target)?.frame else { return }
        let ins = cv.adjustedContentInset
        let topGap: CGFloat = 8, bottomGap: CGFloat = 70     // the floating search bar covers the bottom
        let visTop = cv.contentOffset.y + ins.top + topGap
        let visBottom = cv.contentOffset.y + cv.bounds.height - ins.bottom - bottomGap
        var y = cv.contentOffset.y
        if f.minY < visTop {
            y = f.minY - ins.top - topGap
        } else if f.maxY > visBottom {
            y = f.maxY - cv.bounds.height + ins.bottom + bottomGap
        } else {
            return                                            // already visible: leave the grid exactly where it is
        }
        let minY = -ins.top
        let maxY = max(minY, cv.contentSize.height - cv.bounds.height + ins.bottom)
        cv.setContentOffset(CGPoint(x: 0, y: min(maxY, max(minY, y))), animated: false)
        reportTop()
    }

    private func reportTop() {
        guard let top = cv.indexPathsForVisibleItems.min(), has(flat(top)) else { return }
        cv.accessibilityValue = "top \(flat(top))"      // UI tests read where the grid is
        onTopChanged?(rows[flat(top)].p, flat(top))
    }

    func scrollViewDidEndDecelerating(_ sv: UIScrollView) { setFling(false); reportTop() }

    func scrollViewDidScrollToTop(_ sv: UIScrollView) { reportTop() }     // status bar tap

    func scrollViewDidEndDragging(_ sv: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { setFling(false); reportTop() }
    }

    // Fast fling: no server thumbs for tiles that are only flying past (Immich does the same); the
    // ones on screen when it slows down are asked for at once.
    private var flingOn = false
    private var lastScrollT: CFTimeInterval = 0
    private var lastScrollY: CGFloat = 0

    private func setFling(_ on: Bool) {
        guard on != flingOn else { return }
        flingOn = on
        ImageLoader.shared.setFlinging(on)
    }

    private func trackFling(_ y: CGFloat) {
        let now = CACurrentMediaTime()
        let dt = now - lastScrollT
        if dt > 0, dt < 0.25 {
            if abs(y - lastScrollY) / CGFloat(dt) > 2500 {         // points per second
                flingOn = true
                ImageLoader.shared.setFlinging(true)                // every frame: it lapses by itself when frames stop
            } else {
                setFling(false)
            }
        }
        lastScrollT = now
        lastScrollY = y
    }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        guard g.state == .changed else { return }
        var c = columns
        if g.scale > 1.3 { c = max(1, columns - 1) }
        else if g.scale < 0.77 { c = min(8, columns + 1) }
        else { return }
        g.scale = 1
        if c != columns {
            columns = c
            UserDefaults.standard.set(c, forKey: "columns")
            UIView.animate(withDuration: 0.2) {
                self.layout.invalidateLayout()
                self.cv.layoutIfNeeded()
            }
        }
    }

    // MARK: data source

    func numberOfSections(in collectionView: UICollectionView) -> Int { starts.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { count(section) }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                        at indexPath: IndexPath) -> UICollectionReusableView {
        let h = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "h", for: indexPath) as! AlbumHeader
        configure(h, indexPath.section)
        return h
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        referenceSizeForHeaderInSection section: Int) -> CGSize {
        groupByAlbum && !rows.isEmpty ? CGSize(width: collectionView.bounds.width, height: 36) : .zero
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "c", for: indexPath) as! ThumbCell
        let i = flat(indexPath)
        if has(i) { fill(cell, i) } else { fillBlank(cell, i) }
        return cell
    }

    /// A slot whose row has not arrived: no buttons or labels yet, but already its thumbnail when the
    /// album's path list knows it (Immich-style: the image is there before its details).
    private func fillBlank(_ cell: ThumbCell, _ i: Int) {
        cell.setPin(false)
        let p = thumbPathAt?(i)
        cell.blank(keep: p)
        if let p = p { cell.configure(path: p, fit: shape == .fit) }
    }

    var thumbPathAt: ((Int) -> String?)?
    var pathsVersion = 0

    /// The album's path list arrived (or was dropped): tiles on screen still waiting for their row get
    /// their thumbnail now, and the look-ahead starts on the rows around them.
    func pathsChanged() {
        guard isViewLoaded else { return }
        for case let cell as ThumbCell in cv.visibleCells {
            guard let at = cv.indexPath(for: cell) else { continue }
            let i = flat(at)
            if !has(i) { fillBlank(cell, i) }
        }
        updateLookahead(force: true)
    }

    private func fill(_ cell: ThumbCell, _ i: Int) {
        cell.configure(path: rows[i].p, fit: shape == .fit)
        decorate(cell, i)
        cell.onHeart = { [weak self] in self?.onFavToggle?(i) }
        cell.onPick = { [weak self] in
            guard let self = self else { return }
            if !self.selecting { self.onBeginSelect?(i) } else { self.toggleSelection(i) }
        }
        cell.onCopy = { [weak self] id in self?.copyField(id, at: i) }
    }

    /// Rows are kept this far ahead of the last tile on screen (5 pages), so their thumbs are loading
    /// long before you get there.
    private let keepAhead = 1000

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        // #106 wrong thumbs after a sort change: a re-sort refills only the tiles on screen, but tiles the
        // grid had already prepared just off screen (prefetch) came in later still showing the old order.
        // Refill every tile as it appears (configure() skips the reload when the path is unchanged).
        // Only a tile that shows another image than its slot wants is refilled (no extra work while scrolling).
        if let c = cell as? ThumbCell {
            let i = flat(indexPath)
            let want = has(i) ? rows[i].p : (thumbPathAt?(i) ?? "")
            if c.key != want {
                if has(i) { fill(c, i) } else { fillBlank(c, i) }
            } else if c.stamp != decorStamp {
                decorate(c, i)      // #107: prepared off screen before the labels changed
            }
            c.reloadIfEmpty()
        }
        if !sparse && flat(indexPath) >= rows.count - keepAhead { onNearEnd?() }
    }

    // MARK: look-ahead (Immich-style: thumbs for the next screens load before you scroll to them)

    private var lastLookFirst = -1
    private var lastOffsetY: CGFloat = 0
    private var scrollingDown = true

    func scrollViewDidScroll(_ sv: UIScrollView) {
        let y = sv.contentOffset.y
        if abs(y - lastOffsetY) > 1 { scrollingDown = y > lastOffsetY; lastOffsetY = y }
        // #96: only a real scroll (a screen of travel this drag, or a fast fling) brings the jump
        // arrow; small drags and taps never do
        if sv.isDragging || sv.isDecelerating {
            if !longScroll && (abs(y - dragStartY) > sv.bounds.height || flingOn) { longScroll = true }
            if longScroll { showJumpButtons() }
        }
        if sv.isDragging || sv.isDecelerating { trackFling(y) }
        updateLookahead(force: false)
    }

    /// About 6 screens ahead in the scroll direction and 2 behind, nearest first. Only recomputed
    /// when the top row changes, so scrolling itself stays cheap.
    private func updateLookahead(force: Bool) {
        guard isViewLoaded, !rows.isEmpty else { return }
        loadIfNearBottom()
        let vis = cv.indexPathsForVisibleItems
        guard let lo = vis.min(), let hi = vis.max() else { return }
        // one page arrives at a time: after each one (and on every scroll) ask again until the rows
        // are keepAhead past the screen. Tiles on screen can be past the loaded rows (blank), so clamp.
        if !sparse && flat(hi) >= rows.count - keepAhead && rows.count < itemTotal { onNearEnd?() }
        let first = min(flat(lo), rows.count - 1), last = min(flat(hi), rows.count - 1)
        if !force && abs(first - lastLookFirst) < max(columns, 1) { return }
        lastLookFirst = first
        if sparse { onNeed?(first, last) }
        let screen = max(last - first + 1, columns * 4)
        let fwd = Array(stride(from: last + 1, to: min(rows.count, last + 1 + screen * 6), by: 1))
        let back = first > 0 ? Array(stride(from: first - 1, through: max(0, first - screen * 2), by: -1)) : []
        let upFwd = first > 0 ? Array(stride(from: first - 1, through: max(0, first - screen * 6), by: -1)) : []
        let upBack = Array(stride(from: last + 1, to: min(rows.count, last + 1 + screen * 2), by: 1))
        let idx = scrollingDown ? fwd + back : upFwd + upBack
        // at most 480: with many columns 8 screens no longer fit in the thumb memory, so the far ones pushed
        // the near ones out again
        ImageLoader.shared.setLookahead(idx.prefix(480).compactMap { rows[$0].isBlank ? thumbPathAt?($0) : rows[$0].p })
    }

    /// Finger up: the scroll view already knows where this fling stops, so that screen's thumbs load now.
    func scrollViewWillEndDragging(_ sv: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        let y = targetContentOffset.pointee.y
        guard abs(y - sv.contentOffset.y) > sv.bounds.height, !rows.isEmpty else { return }
        let rect = CGRect(x: 0, y: y, width: sv.bounds.width, height: sv.bounds.height)
        let idx = (layout.layoutAttributesForElements(in: rect) ?? [])
            .filter { $0.representedElementCategory == .cell }.map { flat($0.indexPath) }.sorted()
        ImageLoader.shared.setLanding(idx.compactMap { has($0) ? rows[$0].p : thumbPathAt?($0) })
    }

    /// #87: with groups collapsed there may be no tiles on screen to ask for the next page, so the
    /// bottom of the content asks instead (grouped views load page by page).
    private func loadIfNearBottom() {
        guard groupByAlbum, !sparse, !rows.isEmpty else { return }
        let h = cv.bounds.height
        if cv.contentOffset.y + h >= cv.contentSize.height - h * 2 { onNearEnd?() }
    }

    /// Header tap: open / close that group; the header stays where it is.
    private func toggleGroup(_ s: Int) {
        guard s < titles.count else { return }
        let t0 = CACurrentMediaTime()
        if toggledGroups.contains(titles[s]) { toggledGroups.remove(titles[s]) } else { toggledGroups.insert(titles[s]) }
        // one reloadData (cost = what is on screen) instead of deleting / inserting every tile of the
        // group: a 10,000-image group took about a second that way
        reloadKeepingHeader(s)
        cv.accessibilityLabel = "toggle ms \(Int((CACurrentMediaTime() - t0) * 1000))"   // UI tests read it
    }

    /// reloadData with group `s`'s header left at the same spot on screen (or at the top when it was
    /// pinned there), then the pages around what is now on screen.
    private func reloadKeepingHeader(_ s: Int) {
        let kind = UICollectionView.elementKindSectionHeader
        let at = IndexPath(item: 0, section: s)
        let top = cv.contentOffset.y + cv.adjustedContentInset.top
        let before = cv.layoutAttributesForSupplementaryElement(ofKind: kind, at: at).map { max(0, $0.frame.minY - top) }
        cv.reloadData()
        cv.layoutIfNeeded()
        // the pinned header's attributes give its pinned spot: ask the layout for the section's natural top
        let minY = -cv.adjustedContentInset.top
        let maxY = max(minY, cv.contentSize.height - cv.bounds.height + cv.adjustedContentInset.bottom)
        if let dy = before, let natural = naturalHeaderY(s) {
            cv.setContentOffset(CGPoint(x: 0, y: min(maxY, max(minY, natural - dy - cv.adjustedContentInset.top))), animated: false)
        }
        loadIfNearBottom()
        lastLookFirst = -1
        updateLookahead(force: true)
    }

    /// Where group `s`'s header sits in the content when nothing is pinned: right after the previous
    /// section's last tile (or the top of the grid).
    private func naturalHeaderY(_ s: Int) -> CGFloat? {
        guard s < cv.numberOfSections else { return nil }
        if s == 0 { return 0 }
        var p = s - 1
        while p >= 0 && cv.numberOfItems(inSection: p) == 0 { p -= 1 }
        if p < 0 {
            return CGFloat(s) * (groupByAlbum ? 36 : 0)
        }
        guard let last = cv.layoutAttributesForItem(at: IndexPath(item: cv.numberOfItems(inSection: p) - 1, section: p)) else { return nil }
        return last.frame.maxY + CGFloat(s - p - 1) * 36
    }

    /// Collapse all / Expand all, keeping the tapped group's header at the same spot on screen.
    private func setAllGroups(collapsed: Bool, keep s: Int) {
        let kind = UICollectionView.elementKindSectionHeader
        let at = IndexPath(item: 0, section: s)
        _ = kind; _ = at
        let t0 = CACurrentMediaTime()
        collapseDefault = collapsed
        toggledGroups = []
        reloadKeepingHeader(s)
        cv.accessibilityLabel = "toggle ms \(Int((CACurrentMediaTime() - t0) * 1000))"
    }

    private func configure(_ h: AlbumHeader, _ s: Int) {
        guard s < titles.count else { h.label.text = ""; return }
        // the server's group size when it sent one (whole album), else the rows loaded so far
        let n = (s < starts.count && starts[s] < rows.count ? rows[starts[s]].pgn : nil) ?? fullCount(s)
        h.label.text = titles[s] + "  ·  " + String(n)
        h.setCollapsed(isCollapsed(s), allCollapsed: collapseDefault)
        h.onTap = { [weak self] in self?.toggleGroup(s) }
        h.onAll = { [weak self] in
            guard let self = self else { return }
            self.setAllGroups(collapsed: !self.collapseDefault, keep: s)
        }
        // #90: select every image of this group (also the ones not loaded yet)
        h.onSelect = { [weak self] in
            guard let self = self, s < self.starts.count else { return }
            let a = self.starts[s]
            self.onSelectGroup?(a..<(a + self.fullCount(s)))
        }
        h.select.accessibilityIdentifier = "group-select-" + titles[s]
        h.label.accessibilityIdentifier = "group-header-" + titles[s]
    }

    // MARK: layout

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        let cols = CGFloat(columns)
        let w = max(floor((collectionView.bounds.width - gap * (cols - 1)) / cols), 20)
        return CGSize(width: w, height: w * shape.heightFactor)
    }

    // MARK: actions

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let i = flat(indexPath)
        guard has(i) else { return }
        if selecting { toggleSelection(i) } else { onOpen?(i) }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath,
                        point: CGPoint) -> UIContextMenuConfiguration? {
        let i = flat(indexPath)
        guard has(i) else { return nil }
        let r = rows[i]
        // #84 / #106: a large preview of the image (was the small tile), full image loads into it
        return UIContextMenuConfiguration(identifier: nil, previewProvider: { BigPreviewVC(row: r) }) { [weak self] _ in
            // #84: up to 8 entries. Labels picked in Settings > Grid > Long press labels come first
            // (tap toggles the label on this image), then Settings > Order > Grid long press menu.
            var items: [UIAction] = []
            // #106: compact label row on top: repeat the last label used, then the picked labels
            var quick: [UIAction] = []
            let haveQ = Set(r.labels.map { $0.lowercased() })
            if let lastL = RecentLabels.list.first, !lastL.isEmpty {
                let on = !r.wd && haveQ.contains(lastL.lowercased())
                quick.append(UIAction(title: "↻ " + lastL, image: UIImage(systemName: on ? "checkmark" : "arrow.clockwise")) { _ in
                    self?.onMenuAction?((on ? "unlabel:" : "label:") + lastL, i)
                })
            }
            // #87: with images selected, the first entry opens the viewer on just those
            if let self = self, self.selecting, !self.selected.isEmpty {
                items.append(UIAction(title: "View selected (\(self.selected.count))", image: UIImage(systemName: "rectangle.stack")) { _ in
                    self.onMenuAction?("viewSelected", i)
                })
            }
            let have = Set(r.labels.map { $0.lowercased() })
            for l in Prefs.gridMenuLabels.prefix(8) {
                let on = !r.wd && have.contains(l.lowercased())
                let a = UIAction(title: l, image: UIImage(systemName: on ? "checkmark" : "tag")) { _ in
                    self?.onMenuAction?((on ? "unlabel:" : "label:") + l, i)
                }
                // the first few labels sit in the compact row, the rest in the list as before
                if quick.count < 4 { quick.append(a) } else { items.append(a) }
            }
            for id in OrderList.gridMenu.visible {
                if items.count >= 8 { break }
                let name = OrderList.gridMenu.name(id)
                switch id {
                case "select":
                    items.append(UIAction(title: "Select", image: UIImage(systemName: "checkmark.circle")) { _ in self?.onBeginSelect?(i) })
                case "copyName":
                    items.append(UIAction(title: name, image: UIImage(systemName: "doc.on.doc")) { _ in Clip.copy(r.n) })
                case "copyPath":
                    items.append(UIAction(title: name, image: UIImage(systemName: "folder")) { _ in Clip.copy(r.p) })
                case "copyHash":
                    if let h = r.h, !h.isEmpty {
                        items.append(UIAction(title: name, image: UIImage(systemName: "number")) { _ in Clip.copy(h) })
                    }
                case "copyMix":
                    if let m = r.mid, !m.isEmpty {
                        items.append(UIAction(title: "Copy mix id " + m, image: UIImage(systemName: "number")) { _ in Clip.copy(m) })
                    }
                case "copyPrompt":
                    if let p = r.pid, !p.isEmpty {
                        items.append(UIAction(title: "Copy prompt id " + p, image: UIImage(systemName: "number")) { _ in Clip.copy(p) })
                    }
                default:
                    let icon = OrderList.gridMenuIcon(id)
                    items.append(UIAction(title: name, image: UIImage(systemName: icon)) { _ in self?.onMenuAction?(id, i) })
                }
            }
            if self?.canPin == true {
                items.append(UIAction(title: r.pin ? "Unpin" : "Pin to top", image: UIImage(systemName: r.pin ? "pin.slash" : "pin")) { _ in
                    self?.onMenuAction?("pin", i)
                })
            }
            guard !quick.isEmpty else { return UIMenu(children: items) }
            let row = UIMenu(title: "", options: .displayInline, children: quick)
            row.preferredElementSize = .small
            return UIMenu(children: [row] + items)
        }
    }
}

/// #84 / #106: hold a grid tile = this large preview (thumbnail at once, then the full image),
/// about 85% of the screen width at the image's own shape.
final class BigPreviewVC: UIViewController {
    private let row: Row
    private let iv = UIImageView()
    private var task: URLSessionDataTask?

    init(row: Row) {
        self.row = row
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        iv.contentMode = .scaleAspectFit
        iv.frame = view.bounds
        iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(iv)
        if let t = API.url("/thumb", ["p": row.p]), let img = ImageLoader.shared.cached(t) { show(img) }
        else { size(for: CGSize(width: 3, height: 4)) }
        if let u = API.url("/img", ["p": row.p]) {
            task = ImageLoader.shared.load(u) { [weak self] img in
                if let img = img { self?.show(img) }
            }
        }
    }

    private func show(_ img: UIImage) {
        iv.image = img
        size(for: img.size)
    }

    private func size(for s: CGSize) {
        let screen = UIScreen.main.bounds.size
        let w = screen.width * 0.86
        let h = min(screen.height * 0.62, w * max(0.5, s.height / max(1, s.width)))
        preferredContentSize = CGSize(width: min(w, h * s.width / max(1, s.height)), height: h)
    }

    deinit { task?.cancel() }
}

extension GridVC: UIGestureRecognizerDelegate {
    /// The filter swipe only arms itself in the bottom strip, so ordinary scrolling is untouched.
    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g === rangeRecognizer, let pan = g as? UIPanGestureRecognizer {
            // a mostly sideways start on an image (vertical = scroll), in or out of selection mode
            guard selecting || onBeginSelect != nil else { return false }
            // #96: a touch that stops a moving grid is never a select, and only a clearly sideways
            // drag selects (a curved thumb scroll used to start selection at 1.2x)
            if cv.isDecelerating || CACurrentMediaTime() - lastScrollT < 0.3 { return false }
            let v = pan.velocity(in: view), t = pan.translation(in: view)
            return abs(v.x) > abs(v.y) * 2.5 && abs(t.x) > abs(t.y) * 2 && index(at: pan.location(in: cv)) != nil
        }
        guard g === swipeUpRecognizer else { return true }
        guard onSwipeUp != nil else { return false }
        let y = g.location(in: view).y
        return y >= view.bounds.height - swipeUpZone
    }

    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        g === swipeUpRecognizer
    }
}

/// Album / group name above its run of images in grouped results. #87: tap = open / close the
/// group (chevron), the button on the right = Collapse all / Expand all.
final class AlbumHeader: UICollectionReusableView {
    let label = UILabel()
    private let chevron = UIImageView()
    private let all = UIButton(type: .system)
    let select = UIButton(type: .system)
    var onTap: (() -> Void)?
    var onAll: (() -> Void)?
    var onSelect: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        chevron.tintColor = UIColor(white: 0.75, alpha: 1)
        chevron.contentMode = .center
        chevron.frame = CGRect(x: 6, y: 0, width: 20, height: bounds.height)
        chevron.autoresizingMask = [.flexibleHeight]
        addSubview(chevron)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = UIColor(white: 0.75, alpha: 1)
        label.frame = CGRect(x: 28, y: 0, width: max(0, bounds.width - 28 - 44 - 72), height: bounds.height)
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(label)
        all.tintColor = UIColor(white: 0.75, alpha: 1)
        all.frame = CGRect(x: max(0, bounds.width - 44), y: 0, width: 44, height: bounds.height)
        all.autoresizingMask = [.flexibleLeftMargin, .flexibleHeight]
        all.addAction(UIAction { [weak self] _ in self?.onAll?() }, for: .touchUpInside)
        addSubview(all)
        select.setTitle("Select", for: .normal)
        select.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        select.tintColor = UIColor(white: 0.75, alpha: 1)
        select.frame = CGRect(x: max(0, bounds.width - 44 - 68), y: 0, width: 64, height: bounds.height)
        select.autoresizingMask = [.flexibleLeftMargin, .flexibleHeight]
        select.accessibilityLabel = "Select all in this group"
        select.addAction(UIAction { [weak self] _ in self?.onSelect?() }, for: .touchUpInside)
        addSubview(select)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func tapped() { onTap?() }

    func setCollapsed(_ collapsed: Bool, allCollapsed: Bool) {
        let cfg = UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)
        chevron.image = UIImage(systemName: collapsed ? "chevron.right" : "chevron.down", withConfiguration: cfg)
        all.setImage(UIImage(systemName: allCollapsed ? "rectangle.expand.vertical" : "rectangle.compress.vertical",
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)), for: .normal)
        all.accessibilityLabel = allCollapsed ? "Expand all groups" : "Collapse all groups"
        all.accessibilityIdentifier = allCollapsed ? "groups-expand-all" : "groups-collapse-all"
        label.accessibilityValue = collapsed ? "collapsed" : "expanded"
        label.accessibilityTraits = .button
    }
}
