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
    let selecting: Bool
    @Binding var selected: Set<Int>
    let onOpen: (Int) -> Void
    let onNearEnd: () -> Void
    let onBeginSelect: (Int) -> Void

    func makeUIViewController(context: Context) -> GridVC {
        let vc = GridVC()
        vc.rows = rows
        vc.shape = shape
        return vc
    }

    func updateUIViewController(_ vc: GridVC, context: Context) {
        vc.onOpen = onOpen
        vc.onNearEnd = onNearEnd
        vc.onBeginSelect = onBeginSelect
        vc.onSelectionChanged = { s in self.selected = s }
        vc.setMode(shape: shape, selecting: selecting, selected: selected)
        vc.apply(rows)
    }
}

// MARK: - Cell

final class ThumbCell: UICollectionViewCell {
    private let iv = UIImageView()
    private let dim = UIView()
    private let check = UIImageView()
    private var task: URLSessionDataTask?
    private var key = ""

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
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        task?.cancel()
        task = nil
        key = ""
        iv.image = nil
        dim.isHidden = true
        check.isHidden = true
    }

    func configure(url: URL?, fit: Bool, selected: Bool) {
        iv.contentMode = fit ? .scaleAspectFit : .scaleAspectFill
        dim.isHidden = !selected
        check.isHidden = !selected
        guard let url = url else { return }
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

    func setSelected(_ s: Bool) {
        dim.isHidden = !s
        check.isHidden = !s
    }
}

// MARK: - Grid controller

final class GridVC: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout,
                    UICollectionViewDataSourcePrefetching {
    var rows: [Row] = []
    var shape: ThumbShape = .tall
    var selecting = false
    var selected: Set<Int> = []
    var onOpen: ((Int) -> Void)?
    var onNearEnd: (() -> Void)?
    var onBeginSelect: ((Int) -> Void)?
    var onSelectionChanged: ((Set<Int>) -> Void)?

    private var cv: UICollectionView!
    private let layout = UICollectionViewFlowLayout()
    private var columns: Int = {
        let v = UserDefaults.standard.integer(forKey: "columns")
        return v == 0 ? 3 : min(max(v, 1), 8)
    }()
    private var lastWidth: CGFloat = 0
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
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if abs(view.bounds.width - lastWidth) > 0.5 {
            lastWidth = view.bounds.width
            layout.invalidateLayout()
        }
    }

    /// Called from SwiftUI on every update: shape, selection mode and the selected set.
    func setMode(shape newShape: ThumbShape, selecting newSelecting: Bool, selected newSelected: Set<Int>) {
        let shapeChanged = newShape != shape
        let modeChanged = newSelecting != selecting
        let selChanged = newSelected != selected
        shape = newShape
        selecting = newSelecting
        selected = newSelected
        guard isViewLoaded else { return }
        if shapeChanged {
            layout.invalidateLayout()
            cv.reloadData()
        } else if modeChanged || selChanged {
            for case let cell as ThumbCell in cv.visibleCells {
                if let ip = cv.indexPath(for: cell) { cell.setSelected(selected.contains(ip.item)) }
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
        if indexPath.item < rows.count {
            cell.configure(url: API.url("/thumb", ["p": rows[indexPath.item].p]),
                           fit: shape == .fit,
                           selected: selected.contains(indexPath.item))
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
        if selecting {
            if selected.contains(i) { selected.remove(i) } else { selected.insert(i) }
            (collectionView.cellForItem(at: indexPath) as? ThumbCell)?.setSelected(selected.contains(i))
            onSelectionChanged?(selected)
        } else {
            onOpen?(i)
        }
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
