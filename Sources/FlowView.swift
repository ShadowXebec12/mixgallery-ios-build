import UIKit

/// A row of pill buttons that wraps onto more lines instead of scrolling sideways. When the pills
/// would need more than `maxRows` lines, the text shrinks step by step (down to `minFont`) until
/// they fit, the way HashPhotos fits all its tags on screen.
final class FlowView: UIView {
    struct Item {
        var title: String
        var id: String
        var on = false
        var tint: UIColor? = nil
        /// resting (not on) background, e.g. the label group's color
        var bg: UIColor? = nil
        var action: () -> Void
        /// long press menu (tap still runs `action`)
        var menu: UIMenu? = nil
    }

    var maxRows = 2
    var baseFont: CGFloat = 13
    var minFont: CGFloat = 9
    var spacing: CGFloat = 5
    /// Stretch every pill to the same width so a single row fills the whole line (quick tags).
    var equalWidths = false
    /// >0: at the smallest font, show at most this many lines and end with a "+N" pill that opens the rest
    var capRows = 0
    private var expanded = false
    private var plus: UIButton?

    private var items: [Item] = []
    private var buttons: [UIButton] = []
    private var height: CGFloat = 0
    private var lastWidth: CGFloat = -1
    private var lastFont: CGFloat = 0

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: height) }

    func set(_ new: [Item]) {
        items = new
        expanded = false
        plus?.removeFromSuperview()
        plus = nil
        buttons.forEach { $0.removeFromSuperview() }
        buttons = new.enumerated().map { i, it in
            let b = UIButton(type: .custom)
            b.accessibilityIdentifier = it.id
            b.accessibilityLabel = it.title
            b.accessibilityValue = it.on ? "on" : "off"
            b.layer.masksToBounds = true
            b.backgroundColor = it.on ? (it.tint ?? .systemBlue) : (it.bg ?? UIColor(white: 0.17, alpha: 0.92))
            b.setTitleColor(.white, for: .normal)
            b.titleLabel?.lineBreakMode = .byTruncatingTail
            b.tag = i
            b.addTarget(self, action: #selector(tapped(_:)), for: .touchUpInside)
            if let m = it.menu { b.menu = m; b.showsMenuAsPrimaryAction = false }
            addSubview(b)
            return b
        }
        lastWidth = -1
        setNeedsLayout()
        layoutIfNeeded()
    }

    @objc private func tapped(_ b: UIButton) {
        guard b.tag < items.count else { return }
        items[b.tag].action()
    }

    private func padX(_ f: CGFloat) -> CGFloat { max(6, f * 0.8) }
    private func pillH(_ f: CGFloat) -> CGFloat { ceil(f * 1.25) + max(6, f * 0.6) }

    private func widths(_ f: CGFloat, maxW: CGFloat) -> [CGFloat] {
        let font = UIFont.systemFont(ofSize: f, weight: .medium)
        return items.map { it in
            let w = (it.title as NSString).size(withAttributes: [.font: font]).width
            return min(ceil(w) + padX(f) * 2, maxW)
        }
    }

    private func rows(_ ws: [CGFloat], maxW: CGFloat) -> Int {
        guard !ws.isEmpty else { return 0 }
        var n = 1, x: CGFloat = 0
        for w in ws {
            if x > 0 && x + spacing + w > maxW { n += 1; x = w } else { x += (x > 0 ? spacing : 0) + w }
        }
        return n
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let W = bounds.width
        guard W > 0 else { return }
        if abs(W - lastWidth) < 0.5 && lastFont > 0 { return }
        lastWidth = W
        // pick the biggest font that fits in maxRows lines
        var f = baseFont
        var ws = widths(f, maxW: W)
        if equalWidths {
            let n = CGFloat(max(items.count, 1))
            let cell = (W - spacing * (n - 1)) / n
            while f > minFont && (ws.max() ?? 0) > cell { f -= 0.5; ws = widths(f, maxW: W) }
            ws = Array(repeating: cell, count: items.count)
        } else {
            while f > minFont && rows(ws, maxW: W) > maxRows { f -= 0.5; ws = widths(f, maxW: W) }
        }
        lastFont = f
        let h = pillH(f)
        let font = UIFont.systemFont(ofSize: f, weight: .medium)
        // too many even at the smallest font: keep the first `shown` pills and a "+N" pill
        var shown = buttons.count
        var plusW: CGFloat = 0
        if capRows > 0 && !expanded && !equalWidths && rows(ws, maxW: W) > capRows {
            func pw(_ n: Int) -> CGFloat {
                ceil(("+\(n)" as NSString).size(withAttributes: [.font: font]).width) + padX(f) * 2
            }
            while shown > 0 && rows(Array(ws[0..<shown]) + [pw(buttons.count - shown)], maxW: W) > capRows { shown -= 1 }
            plusW = pw(buttons.count - shown)
        }
        var x: CGFloat = 0, y: CGFloat = 0
        for (i, b) in buttons.enumerated() {
            b.isHidden = i >= shown
            if i >= shown { continue }
            let w = ws[i]
            if x > 0 && x + spacing + w > W + 0.5 { x = 0; y += h + spacing }
            b.titleLabel?.font = font
            b.setTitle(items[i].title, for: .normal)
            b.contentEdgeInsets = UIEdgeInsets(top: 0, left: padX(f), bottom: 0, right: padX(f))
            b.frame = CGRect(x: x, y: y, width: w, height: h)
            b.layer.cornerRadius = h / 2
            x += w + spacing
        }
        if shown < buttons.count {
            let pb = plus ?? {
                let b = UIButton(type: .custom)
                b.accessibilityIdentifier = "flow-more"
                b.layer.masksToBounds = true
                b.backgroundColor = UIColor(white: 0.30, alpha: 0.95)
                b.setTitleColor(.white, for: .normal)
                b.addAction(UIAction { [weak self] _ in
                    guard let self = self else { return }
                    self.expanded = true
                    self.lastWidth = -1
                    self.setNeedsLayout()
                    self.layoutIfNeeded()
                }, for: .touchUpInside)
                addSubview(b)
                plus = b
                return b
            }()
            if x > 0 && x + spacing + plusW > W + 0.5 { x = 0; y += h + spacing }
            pb.isHidden = false
            pb.titleLabel?.font = font
            pb.setTitle("+\(buttons.count - shown)", for: .normal)
            pb.frame = CGRect(x: x, y: y, width: plusW, height: h)
            pb.layer.cornerRadius = h / 2
        } else {
            plus?.isHidden = true
        }
        let newH = buttons.isEmpty ? 0 : y + h
        if abs(newH - height) > 0.5 {
            height = newH
            invalidateIntrinsicContentSize()
        }
    }
}
