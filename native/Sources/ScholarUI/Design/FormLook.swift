import SwiftUI

/// The app's own form: every section is a card, with its title above and its explanation below. Apply it to a `Form`.
struct CardFormStyle: FormStyle {
    func makeBody(configuration: Configuration) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                ForEach(sections: configuration.content) { section in
                    VStack(alignment: .leading, spacing: Space.s) {
                        if !section.header.isEmpty { section.header.font(.paneTitle).foregroundStyle(Color.primaryText).accessibilityAddTraits(.isHeader).padding(.leading, Space.xs) }
                        VStack(spacing: 0) {
                            ForEach(section.content) { row in
                                if row.id != section.content.first?.id { Hairline().padding(.leading, Space.l) }
                                row.frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).padding(.horizontal, Space.l).padding(.vertical, 10)
                            }
                        }
                        .background { RoundedRectangle(cornerRadius: Radius.container, style: .continuous).fill(Color.raised).elevation(.low) }
                        .overlay { RoundedRectangle(cornerRadius: Radius.container, style: .continuous).strokeBorder(Color.border).allowsHitTesting(false) }
                        if !section.footer.isEmpty { section.footer.padding(.horizontal, Space.xs) }
                    }
                }
            }
            .padding(Space.xl)
        }
        .labeledContentStyle(RowLabelStyle())
        .toggleStyle(SwitchStyle())
        .textFieldStyle(FormFieldStyle())
        .buttonStyle(SecondaryButtonStyle())
    }
}

extension FormStyle where Self == CardFormStyle {
    static var cards: CardFormStyle { CardFormStyle() }
}

/// The name of a setting on the left, and the setting on the right.
private struct RowLabelStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Space.l) {
            configuration.label.font(.documentTitle)
            Spacer(minLength: Space.s)
            configuration.content
        }
    }
}

private struct FormFieldStyle: @MainActor TextFieldStyle {
    // The only way to give a text field a look of its own.
    @MainActor func _body(configuration: TextField<_Label>) -> some View { configuration.plainField() }
}

/// On or off.
struct SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { withMotion(.standard) { configuration.isOn.toggle() } } label: {
            HStack(alignment: .center, spacing: Space.l) {
                VStack(alignment: .leading, spacing: Space.xs) { configuration.label }.multilineTextAlignment(.leading)
                Spacer(minLength: Space.s)
                Capsule().fill(configuration.isOn ? Color.actionFill : .controlBorder).frame(width: 38, height: 22)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(configuration.isOn ? Color.onAction : .white).padding(3).elevation(.low)
                    }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }
}

/// Chooses one of several from a menu, in the app's own button.
struct ChoiceMenu<Value: Hashable>: View {
    let title: String
    let options: [(name: String, value: Value)]
    @Binding var selection: Value

    var body: some View {
        LabeledContent(title) {
            Menu {
                Picker(title, selection: $selection) { ForEach(options, id: \.value) { Text($0.name).tag($0.value) } }.pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 6) {
                    Text(options.first { $0.value == selection }?.name ?? "Choose…").lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.secondaryText)
                }
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(SecondaryButtonStyle())
            .fixedSize()
            .accessibilityLabel(title)
        }
    }
}

/// One of several that can be chosen together.
struct TickStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @State private var isHovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Radius.inner, style: .continuous)
            Button { configuration.isOn.toggle() } label: {
                HStack(spacing: Space.s) {
                    ZStack {
                        shape.fill(configuration.isOn ? Color.actionFill : isHovering ? .hoverFill : .clear)
                        if configuration.isOn {
                            Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.onAction)
                        } else {
                            shape.strokeBorder(Color.controlBorder)
                        }
                    }
                    .frame(width: 16, height: 16)
                    configuration.label
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.checkbox) }
        }
    }
}
