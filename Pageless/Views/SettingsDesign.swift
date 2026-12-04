//
//  SettingsDesign.swift
//  Pageless
//
//  Shared design vocabulary for the editorial Settings sheet and its subviews.
//  Centralizes the serif/sans type tokens, eyebrow+title section header, card
//  surface, primary CTA, and other primitives reused across SettingsView,
//  AISettingsView, and ICloudSettingsView.
//

import SwiftUI
import UIKit

// MARK: - Tokens

enum SettingsDesign {
    static let cardCornerRadius: CGFloat = 18
    static let heroCornerRadius: CGFloat = 22
    static let innerCardCornerRadius: CGFloat = 14
    static let hairline: CGFloat = 0.5

    static let separator = Color(UIColor.separator)
    static let secondaryLabel = Color(UIColor.secondaryLabel)
    static let tertiaryLabel = Color(UIColor.tertiaryLabel)

    static let chipFill = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.10)
            : UIColor.black.withAlphaComponent(0.06)
    })
    static let pillFill = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.12)
            : UIColor.black.withAlphaComponent(0.08)
    })

    /// Ink for text and spinners on an amber fill, in both modes. White on amber is about 3:1;
    /// this warm near-black is about 7:1 on light amber and 9:1 on dark.
    static let onAmber = Color(red: 0.13, green: 0.09, blue: 0.03)

    /// Display font for editorial titles in Settings. Uses the system sans-serif so
    /// the screen matches the rest of the app's typography.
    static func displayFont(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight)
    }
}

// MARK: - Section header (eyebrow + serif title ending in a period)

struct SettingsSectionHeader: View {
    let eyebrow: String
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(eyebrow.uppercased())
                .font(.caption2.weight(.semibold))
                .tracking(1.5)
                .foregroundStyle(SettingsDesign.secondaryLabel)
            Text(title)
                .font(.title3.weight(.bold))
                .tracking(-0.2)
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.bottom, 10)
        // Section headings are chrome: they grow with text size, short of the largest sizes.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Card surface

struct SettingsCard<Content: View>: View {
    var cornerRadius: CGFloat = SettingsDesign.cardCornerRadius
    @ViewBuilder var content: Content

    var body: some View {
        content
            .background(
                Color.cardWhite,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
    }
}

// MARK: - Hairline divider

struct SettingsHairline: View {
    var body: some View {
        Rectangle()
            .fill(SettingsDesign.separator)
            .frame(height: SettingsDesign.hairline)
    }
}

// MARK: - Section footer (italic-serif)

struct SettingsCardFooter: View {
    let text: String

    var body: some View {
        VStack(spacing: 0) {
            SettingsHairline()
            Text(text)
                .font(.caption2.italic())
                .foregroundStyle(SettingsDesign.secondaryLabel)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
        }
    }
}

// MARK: - Custom sheet header (serif title + black "Done" pill or back chevron)

struct SettingsSheetHeader: View {
    var title: String = "Settings"
    var titleStyle: Style = .display
    var backLabel: String?
    var onBack: (() -> Void)?
    var onDone: (() -> Void)?

    enum Style {
        case display
        case subview
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack {
            if let backLabel, let onBack {
                Button(action: onBack) {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.left")
                            .font(.callout.weight(.semibold))
                        // At accessibility sizes the chevron alone leaves the title and Done room.
                        if !dynamicTypeSize.isAccessibilitySize {
                            Text(backLabel)
                                .font(.subheadline)
                                .opacity(0.7)
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(.primary)
                }
                .accessibilityLabel(backLabel)
                .accessibilityIdentifier("settings.back")
            } else {
                Text(title)
                    .font(.title.weight(.bold))
                    .tracking(-0.4)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            Spacer()
            if titleStyle == .subview {
                Text(title)
                    .font(.headline)
                    .tracking(-0.2)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .layoutPriority(1)
                Spacer()
            }
            if let onDone {
                Button(action: onDone) {
                    Text("Done")
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                        .foregroundStyle(Color.cream)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(Color.primary, in: Capsule())
                        .fixedSize()
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 14)
        // Fixed one-row chrome: the title, back label and Done pill share the width.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

// MARK: - Native edge-swipe back navigation

/// Restores UIKit's interactive pop gesture for settings destinations that use a custom
/// header and hide the system navigation bar/back button.
private struct SettingsInteractiveBackGesture: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        Resolver()
    }

    func updateUIViewController(_ viewController: UIViewController, context: Context) {
        (viewController as? Resolver)?.installIfPossible()
    }

    private final class Resolver: UIViewController {
        private lazy var gestureDelegate = SettingsPopGestureDelegate()
        private weak var installedNavigationController: UINavigationController?
        private var previousGestureDelegate: UIGestureRecognizerDelegate?

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            installIfPossible()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            installIfPossible()
        }

        override func willMove(toParent parent: UIViewController?) {
            if parent == nil {
                restoreGestureDelegate()
            }
            super.willMove(toParent: parent)
        }

        func installIfPossible() {
            guard let navigationController,
                  let popGesture = navigationController.interactivePopGestureRecognizer else {
                return
            }

            if installedNavigationController !== navigationController {
                restoreGestureDelegate()
                installedNavigationController = navigationController
                previousGestureDelegate = popGesture.delegate
            }

            gestureDelegate.navigationController = navigationController
            popGesture.delegate = gestureDelegate
            popGesture.isEnabled = true
        }

        private func restoreGestureDelegate() {
            guard let navigationController = installedNavigationController,
                  let popGesture = navigationController.interactivePopGestureRecognizer else {
                installedNavigationController = nil
                previousGestureDelegate = nil
                return
            }

            if popGesture.delegate === gestureDelegate {
                popGesture.delegate = previousGestureDelegate
            }
            installedNavigationController = nil
            previousGestureDelegate = nil
            gestureDelegate.navigationController = nil
        }
    }
}

private final class SettingsPopGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    weak var navigationController: UINavigationController?

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        (navigationController?.viewControllers.count ?? 0) > 1
    }
}

extension View {
    /// Keeps the custom settings header while restoring the native left-edge swipe gesture.
    func settingsInteractiveBackGesture() -> some View {
        background(SettingsInteractiveBackGesture().frame(width: 0, height: 0))
    }
}

// MARK: - Press feedback

/// Press feedback for Settings' filled buttons: a small scale on `AppMotion.press`, opacity only
/// under Reduce Motion. The label keeps its own geometry, so Button Shapes adds nothing around it.
struct SettingsPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(AppMotion.press, value: configuration.isPressed)
    }
}

// MARK: - Primary amber CTA

/// The one filled action on a Settings page: brand amber with dark ink.
struct SettingsPrimaryButton: View {
    let title: String
    var isLoading: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                // The title keeps its space while loading, so the button never changes size.
                Text(title)
                    .font(.callout.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .opacity(isLoading ? 0 : 1)
                if isLoading {
                    ProgressView()
                        .tint(SettingsDesign.onAmber)
                }
            }
            .foregroundStyle(SettingsDesign.onAmber)
            .frame(maxWidth: .infinity, minHeight: 22)
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
            .background(Color.amber, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(isDisabled ? 0.45 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(SettingsPressButtonStyle())
        .disabled(isDisabled || isLoading)
    }
}

// MARK: - Text link button

/// A secondary text action ("Restore purchases", "Try again"). Primary ink, semibold, no tint:
/// Settings keeps amber for fills and icons, where light-mode amber text would fall to ~3:1.
struct SettingsTextLinkButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Legal footer row

struct SettingsLegalLinks: View {
    var body: some View {
        // At large text sizes the two links stack instead of wrapping mid-word.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                link("Privacy Policy", LegalURLs.privacyPolicy)
                Text("·").foregroundStyle(SettingsDesign.tertiaryLabel)
                link("Terms of Use", LegalURLs.termsOfUse)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 6) {
                link("Privacy Policy", LegalURLs.privacyPolicy)
                link("Terms of Use", LegalURLs.termsOfUse)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.caption2)
    }

    /// Primary ink with an underline: reads as a link without a tint.
    private func link(_ title: String, _ url: URL) -> some View {
        Link(destination: url) {
            Text(title)
                .underline()
                .foregroundStyle(.primary)
        }
    }
}

// MARK: - Editorial toggle row (used inside cards in subviews)

struct SettingsToggleRow<Label: View>: View {
    @Binding var isOn: Bool
    var isDisabled: Bool = false
    @ViewBuilder var label: () -> Label

    var body: some View {
        Toggle(isOn: $isOn) {
            label()
        }
        .disabled(isDisabled)
        .padding(.vertical, 10)
        .padding(.horizontal, 4)
    }
}

struct SettingsRowLabel: View {
    let title: String
    let caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.callout)
                .foregroundStyle(.primary)
            Text(caption)
                .font(.caption2)
                .foregroundStyle(SettingsDesign.secondaryLabel)
                .lineSpacing(1)
                .multilineTextAlignment(.leading)
        }
    }
}
