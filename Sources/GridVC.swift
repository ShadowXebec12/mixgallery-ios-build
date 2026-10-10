import SwiftUI
import UIKit

// MARK: - SwiftUI wrapper

struct GridRepresentable: UIViewControllerRepresentable {
    let rows: [Row]
    let onOpen: (Int) -> Void
    let onNearEnd: () -> Void

    func makeUIViewController(context: Context) -> GridVC {
        let vc = GridVC()
        vc.onOpen = onOpen
        vc.onNearEnd = onNearEnd
        vc.rows = rows
        return vc
    }

    func updateUIViewController(_ vc: GridVC, context: Context) {
        vc.onOpen = onOpen
        vc.onNearEnd = onNearEnd
        vc.apply(rows)
    }
}

// MARK: - Cell

final class ThumbCell: UICollectionViewCell {
    private let iv = UIImageView()
    private var task: URLSessionDataTask?
    private var key = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = UIColor(white: 0.13, alpha: 1)
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.frame = contentView.bounds
        iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(iv)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        task?.cancel()
        task = nil
        key = ""
        iv.image = nil
    }

    func configure(url: URL?) {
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
}

// MARK: - Grid controller

final class GridVC: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout,
                    UICollectionViewDataSourcePrefetching {
    var rows: [Row] = []
    var onOpen: ((Int) -> Void)?
    var onNearEnd: (() -> Void)?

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
        view.addSubview(cv)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        cv.addGestureRecognizer(pinch)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if abs(view.bounds.width - lastWidth) > 0.5 {
            lastWidth = view.bounds.width
            layout.invalidateLayout()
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
            cell.configure(url: API.url("/thumb", ["p": rows[indexPath.item].p]))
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
        let w = floor((collectionView.bounds.width - gap * (cols - 1)) / cols)
        return CGSize(width: max(w, 20), height: max(w, 20) * 1.5)
    }

    // MARK: actions

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        onOpen?(indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath,
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard indexPath.item < rows.count else { return nil }
        let r = rows[indexPath.item]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            var items: [UIAction] = [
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
