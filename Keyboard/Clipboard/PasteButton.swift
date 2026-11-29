import UIKit

/// A "Paste" button for what you've just copied. It reads the clipboard only when
/// tapped, so iOS's "Allow Paste?" (if you haven't chosen Allow) comes right after
/// you tap Paste, never out of the blue.
///
/// Apple's own paste button (`UIPasteControl`) would skip that question, but in a
/// keyboard it draws blank and does nothing (tested on iOS 27.2 in the Simulator).
/// `useSystemButton` keeps it here to try again on future iOS versions.
final class PasteButton: UIView {
    static var useSystemButton = false

    /// Called with the pasted text.
    var onPaste: ((String) -> Void)?
    private let control: UIControl

    init(foreground: UIColor, background: UIColor) {
        if Self.useSystemButton {
            let config = UIPasteControl.Configuration()
            config.displayMode = .iconAndLabel
            config.cornerStyle = .capsule
            config.baseForegroundColor = foreground
            config.baseBackgroundColor = background
            control = UIPasteControl(configuration: config)
        } else {
            let button = UIButton(type: .system)
            button.setTitle("📋 Paste", for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
            button.setTitleColor(foreground, for: .normal)
            control = button
        }
        super.init(frame: .zero)
        if let paste = control as? UIPasteControl {
            pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
            paste.target = self
        } else {
            control.addAction(UIAction { [weak self] _ in
                if let text = UIPasteboard.general.string, !text.isEmpty { self?.onPaste?(text) }
            }, for: .touchUpInside)
        }
        control.translatesAutoresizingMaskIntoConstraints = false
        addSubview(control)
        NSLayoutConstraint.activate([
            control.topAnchor.constraint(equalTo: topAnchor),
            control.bottomAnchor.constraint(equalTo: bottomAnchor),
            control.leadingAnchor.constraint(equalTo: leadingAnchor),
            control.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        let size = control.intrinsicContentSize
        return CGSize(width: max(size.width, 96), height: max(size.height, 32))
    }

    override func canPaste(_ itemProviders: [NSItemProvider]) -> Bool {
        itemProviders.contains { $0.canLoadObject(ofClass: NSString.self) }
    }

    override func paste(itemProviders: [NSItemProvider]) {
        guard let provider = itemProviders.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return }
        _ = provider.loadObject(ofClass: NSString.self) { [weak self] object, _ in
            guard let text = object as? String, !text.isEmpty else { return }
            DispatchQueue.main.async { self?.onPaste?(text) }
        }
    }
}
