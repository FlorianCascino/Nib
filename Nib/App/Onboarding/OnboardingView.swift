import SwiftUI

struct OnboardingView: View {
    enum Step: Int, CaseIterable {
        case welcome, accessibility, notifications, done
    }

    var onFinish: () -> Void

    @Environment(AppModel.self) private var model
    @State private var step: Step = .welcome
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Spacing.l) {
            OnboardingMascot()
                .frame(height: 72)
                .padding(.top, Spacing.l)

            Group {
                switch step {
                case .welcome: welcome
                case .accessibility: accessibility
                case .notifications: notifications
                case .done: done
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .transition(reduceMotion ? .opacity : .push(from: .trailing))

            footer
        }
        .padding(Spacing.l)
        .frame(width: 520, height: 460)
        .onAppear { model.permissions.refresh() }
        .animation(reduceMotion ? nil : .snappy, value: step)
    }

    // MARK: Steps

    private var welcome: some View {
        StepText(
            title: "Hi, I'm Nib.",
            message: "I live in your menu bar and keep your clipboard, Office shortcuts and focus sessions close at hand. Everything stays on this Mac."
        )
    }

    private var accessibility: some View {
        VStack(spacing: Spacing.m) {
            StepText(
                title: "Let me paste for you",
                message: "To paste from your clipboard history and run app shortcuts, Nib needs Accessibility access. macOS asks you to turn it on in System Settings → Privacy & Security → Accessibility."
            )
            PermissionRow(
                title: "Accessibility",
                isGranted: model.permissions.isAccessibilityTrusted,
                actionTitle: "Open System Settings"
            ) {
                model.permissions.promptForAccessibility()
                model.permissions.openAccessibilitySettings()
            }
        }
    }

    private var notifications: some View {
        VStack(spacing: Spacing.m) {
            StepText(
                title: "Focus timer alerts",
                message: "Optional: let Nib tell you when a focus session or break ends."
            )
            PermissionRow(
                title: "Notifications",
                isGranted: model.permissions.notificationsAllowed,
                actionTitle: "Allow Notifications"
            ) {
                Task { await model.permissions.requestNotifications() }
            }
        }
    }

    private var done: some View {
        StepText(
            title: "All set",
            message: "Click the drop in the menu bar to open Nib. Press ⌘⇧V anywhere to open your clipboard history. You can reopen this guide from Settings → General."
        )
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            if step != .welcome {
                Button("Back") { move(by: -1) }
                    .buttonStyle(.glass)
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.rawValue) { item in
                    Circle()
                        .fill(item == step ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: 7, height: 7)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
            Spacer()
            if step == .done {
                Button("Start using Nib") { onFinish() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(nextTitle) { move(by: 1) }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var nextTitle: String {
        switch step {
        case .accessibility where !model.permissions.isAccessibilityTrusted: "Later"
        case .notifications where !model.permissions.notificationsAllowed: "Skip"
        default: "Continue"
        }
    }

    private func move(by offset: Int) {
        if let next = Step(rawValue: step.rawValue + offset) { step = next }
    }
}

private struct StepText: View {
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: Spacing.s) {
            Text(title).font(.title.weight(.semibold))
            Text(message)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 400)
    }
}

private struct PermissionRow: View {
    let title: String
    let isGranted: Bool
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        GlassCard {
            HStack {
                Image(systemName: isGranted ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(isGranted ? Color.green : Color.secondary)
                    .font(.title2)
                    .contentTransition(.symbolEffect(.replace))
                Text(title).font(.headline)
                Spacer()
                if isGranted {
                    Text("Granted").foregroundStyle(.secondary)
                } else {
                    Button(actionTitle, action: action)
                        .buttonStyle(.glass)
                }
            }
        }
        .frame(maxWidth: 400)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isGranted ? "Granted" : "Not granted")
    }
}

/// Placeholder until the mascot sprite lands in T7.
private struct OnboardingMascot: View {
    var body: some View {
        Image(systemName: "drop.fill")
            .resizable()
            .scaledToFit()
            .foregroundStyle(NibColor.ink)
            .accessibilityHidden(true)
    }
}
