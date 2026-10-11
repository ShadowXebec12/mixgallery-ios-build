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
    let onBeginSelect: (Int) -> Void
    let onFavToggle: (Int) -> Void
    var onSwipeUp: (() -> Void)? = nil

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
        vc.isV3 = isV3
        vc.setMode(shape: shape, columns: columns, tileButtons: tileButtons, ratingsVersion: ratingsVersion,
                   selecting: selecting, selected: selected)
        vc.apply(rows)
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
    private var task: URLSessionDataTask?
    private var key = ""
    var onHeart: (() -> Void)?
    var onPick: (() -> Void)?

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
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        task?.cancel()
        task = nil
        key = ""
        iv.image = nil
        onHeart = nil
        onPick = nil
    }

    @objc private func heartTapped() { onHeart?() }
    @objc private func pickTapped() { onPick?() }

    func configure(url: URL?, fit: Bool) {
        iv.contentMode = fit ? .scaleAspectFit : .scaleAspectFill
        guard let url = url else { return }
        if key == url.absoluteString, iv.image != nil { return }
        key = url.absoluteString
        if let hit = ImageLoader.shared.cached(url) {
            iv.image = hit
            return
        }
        let myKey = key
        task = ImageLoader.shared.load(url) { [weak self] img in
            guard let self = self, self.key == myKey else { return }
            self.iv.image = img
        }
    }

    /// Selection state plus the optional per-image buttons (heart, select circle, star badge).
    func decorate(selected: Bool, buttons: Bool, fav: Bool, starCount: Int) {
        dim.isHidden = !selected
        check.isHidden = !selected || buttons
        heart.isHidden = !buttons
        pick.isHidden = !buttons
        stars.isHidden = !buttons || starCount <= 0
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
}

// MARK: - Grid controller

final class GridVC: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout,
                    UICollectionViewDataSourcePrefetching {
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
    var onFavToggle: ((Int) -> Void)?
    var onSelectionChanged: ((Set<Int>) -> Void)?
    var onSwipeUp: (() -> Void)?

    private var cv: UICollectionView!
    private let layout = UICollectionViewFlowLayout()
    private var lastWidth: CGFloat = 0
    private var lastRatings = -1
    private let gap: CGFloat = 2

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        layout.minimumInteritemSpacing = gap
        layout.minimumLineSpacing = gap
        cv = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        cv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cv.backgroundColor = .black
        cv.alwaysBounceVertical = true
        cv.dataSource = self
        cv.delegate = self
        cv.prefetchDataSource = self
        cv.register(ThumbCell.self, forCellWithReuseIdentifier: "c")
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
        guard isViewLoaded else { return }
        if relayout {
            layout.invalidateLayout()
            cv.reloadData()
        } else if redecorate {
            for case let cell as ThumbCell in cv.visibleCells {
                if let ip = cv.indexPath(for: cell) { decorate(cell, ip.item) }
            }
        }
    }

    func apply(_ new: [Row]) {
        let old = rows.count
        rows = new
        guard isViewLoaded else { return }
        if old > 0 && new.count > old {
            let paths = (old..<new.count).map { IndexPath(item: $0, section: 0) }
            cv.performBatchUpdates({ self.cv.insertItems(at: paths) }, completion: nil)
        } else if new.count != old || old == 0 {
            cv.reloadData()
        }
    }

    private func decorate(_ cell: ThumbCell, _ i: Int) {
        guard i < rows.count else { return }
        let r = rows[i]
        cell.decorate(selected: selected.contains(i),
                      buttons: tileButtons,
                      fav: RatingsStore.shared.isFav(r.p, v3: isV3),
                      starCount: RatingsStore.shared.star(r.p, fallback: r.stars))
    }

    private func toggleSelection(_ i: Int) {
        if selected.contains(i) { selected.remove(i) } else { selected.insert(i) }
        if let cell = cv.cellForItem(at: IndexPath(item: i, section: 0)) as? ThumbCell { decorate(cell, i) }
        onSelectionChanged?(selected)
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

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { rows.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "c", for: indexPath) as! ThumbCell
        let i = indexPath.item
        if i < rows.count {
            cell.configure(url: API.url("/thumb", ["p": rows[i].p]), fit: shape == .fit)
            decorate(cell, i)
            cell.onHeart = { [weak self] in self?.onFavToggle?(i) }
            cell.onPick = { [weak self] in
                guard let self = self else { return }
                if !self.selecting { self.onBeginSelect?(i) } else { self.toggleSelection(i) }
            }
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for ip in indexPaths where ip.item < rows.count {
            if let u = API.url("/thumb", ["p": rows[ip.item].p]) { ImageLoader.shared.prefetch(u) }
        }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if indexPath.item >= rows.count - 40 { onNearEnd?() }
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
        let i = indexPath.item
        guard i < rows.count else { return }
        if selecting { toggleSelection(i) } else { onOpen?(i) }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath,
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard indexPath.item < rows.count else { return nil }
        let i = indexPath.item
        let r = rows[i]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            var items: [UIAction] = [
                UIAction(title: "Select", image: UIImage(systemName: "checkmark.circle")) { _ in self?.onBeginSelect?(i) },
                UIAction(title: "Copy filename", image: UIImage(systemName: "doc.on.doc")) { _ in Clip.copy(r.n) },
                UIAction(title: "Copy path", image: UIImage(systemName: "folder")) { _ in Clip.copy(r.p) },
            ]
            if let m = r.mid, !m.isEmpty {
                items.append(UIAction(title: "Copy mix id " + m, image: UIImage(systemName: "number")) { _ in Clip.copy(m) })
            }
            if let p = r.pid, !p.isEmpty {
                items.append(UIAction(title: "Copy prompt id " + p, image: UIImage(systemName: "number")) { _ in Clip.copy(p) })
            }
            return UIMenu(children: items)
        }
    }
}

extension GridVC: UIGestureRecognizerDelegate {
    /// The filter swipe only arms itself in the bottom strip, so ordinary scrolling is untouched.
    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === swipeUpRecognizer else { return true }
        let y = g.location(in: view).y
        return y >= view.bounds.height - swipeUpZone
    }

    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        g === swipeUpRecognizer
    }
}
