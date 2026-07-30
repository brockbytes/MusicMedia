import SwiftUI
import UIKit
import TOCropViewController

struct ImageCropView: UIViewControllerRepresentable {
    let initialImage: UIImage
    let onCrop: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    
    func makeUIViewController(context: Context) -> ProfileImageCropContainerViewController {
        let controller = ProfileImageCropContainerViewController(image: initialImage)
        controller.onCrop = { image in
            onCrop(image)
            dismiss()
        }
        controller.onCancel = {
            dismiss()
        }
        return controller
    }
    
    func updateUIViewController(_ uiViewController: ProfileImageCropContainerViewController, context: Context) {}
}

final class ProfileImageCropContainerViewController: UIViewController, TOCropViewControllerDelegate {
    var onCrop: ((UIImage) -> Void)?
    var onCancel: (() -> Void)?
    
    private let cropViewController: TOCropViewController
    private let bottomBar = CropBottomToolbar()
    private var bottomBarHeightConstraint: NSLayoutConstraint?
    private var didInitialCropLayout = false
    
    private let toolbarContentHeight: CGFloat = 48
    private let cropToolbarGap: CGFloat = 16
    
    init(image: UIImage) {
        cropViewController = TOCropViewController(croppingStyle: .circular, image: image)
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        view.backgroundColor = .black
        
        cropViewController.aspectRatioPreset = .presetSquare
        cropViewController.aspectRatioLockEnabled = true
        cropViewController.resetAspectRatioEnabled = false
        cropViewController.rotateButtonsHidden = true
        cropViewController.rotateClockwiseButtonHidden = false
        cropViewController.resetButtonHidden = true
        cropViewController.doneButtonHidden = true
        cropViewController.cancelButtonHidden = true
        cropViewController.aspectRatioPickerButtonHidden = true
        cropViewController.delegate = self
        
        addChild(cropViewController)
        cropViewController.view.translatesAutoresizingMaskIntoConstraints = false
        cropViewController.view.clipsToBounds = true
        view.addSubview(cropViewController.view)
        cropViewController.didMove(toParent: self)
        
        cropViewController.toolbar.isHidden = true
        cropViewController.toolbar.isUserInteractionEnabled = false
        
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bottomBar)
        
        bottomBar.onCancel = { [weak self] in
            self?.onCancel?()
        }
        bottomBar.onChoose = { [weak self] in
            self?.cropViewController.commitCurrentCrop()
        }
        bottomBar.onRotateCounterClockwise = { [weak self] in
            self?.cropViewController.toolbar.rotateCounterclockwiseButton.sendActions(for: .touchUpInside)
        }
        bottomBar.onReset = { [weak self] in
            self?.cropViewController.resetCropViewLayout()
        }
        bottomBar.onRotateClockwise = { [weak self] in
            self?.cropViewController.toolbar.rotateClockwiseButton?.sendActions(for: .touchUpInside)
        }
        
        let bottomBarHeight = bottomBar.heightAnchor.constraint(equalToConstant: toolbarContentHeight)
        bottomBarHeightConstraint = bottomBarHeight
        
        NSLayoutConstraint.activate([
            cropViewController.view.topAnchor.constraint(equalTo: view.topAnchor),
            cropViewController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            cropViewController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            cropViewController.view.bottomAnchor.constraint(equalTo: bottomBar.topAnchor, constant: -cropToolbarGap),
            
            bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bottomBarHeight
        ])
        
        updateBottomBarHeight()
        updateCropInsets()
    }
    
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateBottomBarHeight()
        updateCropInsets()
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        
        guard !didInitialCropLayout else { return }
        didInitialCropLayout = true
        updateCropInsets()
    }
    
    private func updateBottomBarHeight() {
        bottomBarHeightConstraint?.constant = toolbarContentHeight + view.safeAreaInsets.bottom
        bottomBar.contentBottomInset = view.safeAreaInsets.bottom
    }
    
    private func updateCropInsets() {
        let bottomInset = toolbarContentHeight + view.safeAreaInsets.bottom + cropToolbarGap
        cropViewController.cropView.cropRegionInsets = UIEdgeInsets(
            top: view.safeAreaInsets.top + 8,
            left: 0,
            bottom: bottomInset,
            right: 0
        )
        cropViewController.resetCropViewLayout()
    }
    
    func cropViewController(
        _ cropViewController: TOCropViewController,
        didCropToCircularImage image: UIImage,
        with cropRect: CGRect,
        angle: Int
    ) {
        onCrop?(image)
    }
    
    func cropViewController(_ cropViewController: TOCropViewController, didFinishCancelled cancelled: Bool) {
        onCancel?()
    }
}

private final class CropBottomToolbar: UIView {
    var onCancel: (() -> Void)?
    var onChoose: (() -> Void)?
    var onRotateCounterClockwise: (() -> Void)?
    var onReset: (() -> Void)?
    var onRotateClockwise: (() -> Void)?
    
    var contentBottomInset: CGFloat = 0 {
        didSet { controlsBottomConstraint?.constant = -(6 + contentBottomInset) }
    }
    
    private var controlsBottomConstraint: NSLayoutConstraint?
    
    private let cancelButton = UIButton(type: .system)
    private let chooseButton = UIButton(type: .system)
    private let rotateLeftButton = CropToolbarIconButton(systemName: "rotate.left")
    private let resetButton = CropToolbarIconButton(systemName: "arrow.counterclockwise")
    private let rotateRightButton = CropToolbarIconButton(systemName: "rotate.right")
    private let toolStack = UIStackView()
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setup() {
        backgroundColor = .black
        
        cancelButton.setTitle("Cancel", for: .normal)
        cancelButton.titleLabel?.font = .systemFont(ofSize: 17, weight: .regular)
        cancelButton.setTitleColor(.systemBlue, for: .normal)
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        
        chooseButton.setTitle("Choose", for: .normal)
        chooseButton.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        chooseButton.setTitleColor(UIColor(red: 1.0, green: 0.82, blue: 0.04, alpha: 1.0), for: .normal)
        chooseButton.addTarget(self, action: #selector(chooseTapped), for: .touchUpInside)
        
        rotateLeftButton.addTarget(self, action: #selector(rotateLeftTapped), for: .touchUpInside)
        resetButton.addTarget(self, action: #selector(resetTapped), for: .touchUpInside)
        rotateRightButton.addTarget(self, action: #selector(rotateRightTapped), for: .touchUpInside)
        
        toolStack.axis = .horizontal
        toolStack.alignment = .center
        toolStack.distribution = .equalSpacing
        toolStack.spacing = 16
        toolStack.addArrangedSubview(rotateLeftButton)
        toolStack.addArrangedSubview(resetButton)
        toolStack.addArrangedSubview(rotateRightButton)
        
        [cancelButton, toolStack, chooseButton].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        
        let bottomConstraint = toolStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
        controlsBottomConstraint = bottomConstraint
        
        NSLayoutConstraint.activate([
            cancelButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            cancelButton.centerYAnchor.constraint(equalTo: toolStack.centerYAnchor),
            cancelButton.heightAnchor.constraint(equalToConstant: 44),
            
            chooseButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            chooseButton.centerYAnchor.constraint(equalTo: toolStack.centerYAnchor),
            chooseButton.heightAnchor.constraint(equalToConstant: 44),
            
            toolStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            bottomConstraint,
            toolStack.heightAnchor.constraint(equalToConstant: 40),
            
            cancelButton.trailingAnchor.constraint(lessThanOrEqualTo: toolStack.leadingAnchor, constant: -12),
            chooseButton.leadingAnchor.constraint(greaterThanOrEqualTo: toolStack.trailingAnchor, constant: 12)
        ])
    }
    
    @objc private func cancelTapped() { onCancel?() }
    @objc private func chooseTapped() { onChoose?() }
    @objc private func rotateLeftTapped() { onRotateCounterClockwise?() }
    @objc private func resetTapped() { onReset?() }
    @objc private func rotateRightTapped() { onRotateClockwise?() }
}

private final class CropToolbarIconButton: UIButton {
    private static let tapSize: CGFloat = 40
    
    init(systemName: String) {
        super.init(frame: .zero)
        
        let image = UIImage(
            systemName: systemName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        )
        setImage(image, for: .normal)
        tintColor = .white
        
        backgroundColor = UIColor.white.withAlphaComponent(0.14)
        layer.cornerRadius = Self.tapSize / 2
        layer.cornerCurve = .continuous
        
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.tapSize),
            heightAnchor.constraint(equalToConstant: Self.tapSize)
        ])
        
        accessibilityTraits = .button
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.65 : 1
            backgroundColor = isHighlighted
                ? UIColor.white.withAlphaComponent(0.24)
                : UIColor.white.withAlphaComponent(0.14)
        }
    }
}
