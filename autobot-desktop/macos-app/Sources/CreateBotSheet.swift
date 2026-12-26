import SwiftUI

/// Clean, joyful "Create / Customize Bot" studio showcasing the 5 animated pet Autobot models & 11 colorways.
struct CreateBotSheet: View {
    @ObservedObject var draft: CreateBotDraftModel
    let onSave: () -> Void

    private var activeArchetype: String {
        BotPalette.canonicalShape(for: draft.shape)
    }

    private var accentColor: Color {
        BotPalette.color(for: draft.color)
    }

    var body: some View {
        VStack(spacing: 18) {
            // Header
            HStack {
                Spacer()
                Text(draft.editingBotId == nil ? "Create new Autobot" : "Customize Autobot")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
            }
            .overlay(alignment: .trailing) {
                Button {
                    draft.isPresented = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
            }

            // Large live animated pet preview on a subtle spotlight stage
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [accentColor.opacity(0.18), accentColor.opacity(0.03), .clear],
                            center: .center,
                            startRadius: 8,
                            endRadius: 56
                        )
                    )
                    .frame(width: 112, height: 112)
                BotAvatarView(shape: activeArchetype, colorId: draft.color, size: 96, active: false)
            }
            .padding(.vertical, 2)

            // Name + Specialty
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Name")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("Name your Autobot", text: $draft.name)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                        )
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Specialty")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("e.g. Incident Triage, App Maintenance, Release Dev", text: $draft.role)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                        )
                }
            }

            // 5 Animated Pet Bot Models & 11 Colors selector card
            VStack(alignment: .leading, spacing: 6) {
                Text("Bot Model & Color")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)

                VStack(spacing: 14) {
                    HStack(spacing: 8) {
                        ForEach(BotPalette.allArchetypes) { arch in
                            let selected = activeArchetype == arch.id
                            Button {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
                                    draft.shape = arch.id
                                }
                            } label: {
                                VStack(spacing: 5) {
                                    BotAvatarView(shape: arch.id, colorId: draft.color, size: 46, active: selected)
                                    Text(arch.label)
                                        .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? .primary : .secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .padding(.horizontal, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .fill(selected ? accentColor.opacity(0.11) : Color.primary.opacity(0.025))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .strokeBorder(selected ? accentColor.opacity(0.55) : Color.primary.opacity(0.06), lineWidth: selected ? 1.6 : 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .help("\(arch.label) — \(arch.subtitle)")
                        }
                    }

                    Divider().opacity(0.5)

                    HStack(spacing: 0) {
                        ForEach(BotPalette.allColors, id: \.id) { entry in
                            let selected = draft.color == entry.id
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    draft.color = entry.id
                                }
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(entry.color)
                                        .frame(width: 22, height: 22)
                                    if selected {
                                        Circle()
                                            .strokeBorder(entry.color.opacity(0.58), lineWidth: 2)
                                            .frame(width: 29, height: 29)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                            .help(entry.label)
                        }
                    }
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                )
            }

            if let err = draft.errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Bottom pill buttons
            HStack(spacing: 12) {
                Button {
                    draft.isPresented = false
                } label: {
                    Text("Cancel")
                        .font(.system(size: 14, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)

                let canSave = !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !draft.saving
                Button(action: onSave) {
                    Text(draft.saving ? "Saving…" : (draft.editingBotId == nil ? "Create" : "Save"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(canSave ? .white : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            Capsule().fill(canSave ? accentColor : Color.primary.opacity(0.12))
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canSave)
            }
        }
        .padding(24)
        .frame(width: 500)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
