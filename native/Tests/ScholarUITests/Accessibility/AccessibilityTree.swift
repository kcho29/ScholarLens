import AppKit
import SwiftUI

/// What VoiceOver would be told about a window, read inside the test process.
@MainActor
struct AccessibleNode {
    var role: String
    var subrole: String
    /// The label, or the title of controls that use that instead.
    var label: String
    var value: String
    var help: String
    var isEnabled: Bool
    var isSelected: Bool
    /// On the screen.
    var frame: CGRect
    /// The class behind it, to find it in the code.
    var kind: String
    var children: [AccessibleNode]

    /// AppKit's views, AppKit's stand-ins for cells and SwiftUI's elements share no Swift protocol, so this asks by name.
    init(_ element: Any, depth: Int = 0) {
        let object = element as AnyObject
        func read(_ object: AnyObject, _ name: String) -> Any? {
            let selector = NSSelectorFromString(name)
            return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
        }
        func attribute(_ name: String) -> Any? {
            let selector = NSSelectorFromString("accessibilityAttributeValue:")
            return object.responds(to: selector) ? object.perform(selector, with: name as NSString)?.takeUnretainedValue() : nil
        }
        func flag(_ name: String, _ attributeName: String) -> Bool? {
            if object.responds(to: NSSelectorFromString("isAccessibility" + name)) { return (object as? NSObject)?.value(forKey: "accessibility" + name) as? Bool }
            return attribute(attributeName) as? Bool
        }
        func first(_ texts: [Any?]) -> String {
            texts.compactMap { ($0 as? String) ?? ($0 as? NSAttributedString)?.string }.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
        }
        let titleElement = (read(object, "accessibilityTitleUIElement") ?? attribute("AXTitleUIElement")).map { $0 as AnyObject }
        role = first([read(object, "accessibilityRole"), attribute("AXRole")])
        subrole = first([read(object, "accessibilitySubrole"), attribute("AXSubrole")])
        label = first([
            read(object, "accessibilityLabel"), read(object, "accessibilityAttributedLabel"), read(object, "accessibilityTitle"), attribute("AXDescription"), attribute("AXTitle"),
            titleElement.flatMap { read($0, "accessibilityValue") }, titleElement.flatMap { read($0, "accessibilityLabel") },
        ])
        value = first([(read(object, "accessibilityValue") ?? attribute("AXValue")).map { "\($0)" }])
        help = first([read(object, "accessibilityHelp"), attribute("AXHelp")])
        isEnabled = flag("Enabled", "AXEnabled") ?? true
        isSelected = flag("Selected", "AXSelected") ?? false
        frame = object.responds(to: NSSelectorFromString("accessibilityFrame")) ? (object as? NSObject)?.value(forKey: "accessibilityFrame") as? CGRect ?? .zero : .zero
        let found = (read(object, "accessibilityChildren") ?? attribute("AXChildren")) as? [Any] ?? []
        children = depth > 60 ? [] : found.map { AccessibleNode($0, depth: depth + 1) }
        kind = String(describing: type(of: object))
    }

    /// SwiftUI describes its views only once something asks for accessibility, as VoiceOver does.
    static func turnOn() {
        let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = NSApplication.shared.perform(selector, with: NSNumber(value: true), with: "AXEnhancedUserInterface" as NSString)
    }

    var all: [AccessibleNode] { [self] + children.flatMap(\.all) }

    func text(depth: Int = 0) -> String {
        let marks = (isEnabled ? "" : " off") + (isSelected ? " selected" : "")
        let line = String(repeating: "  ", count: depth) + "\(role)\(subrole.isEmpty ? "" : "/" + subrole) “\(label)” = “\(value.prefix(60))”\(help.isEmpty ? "" : " help “\(help)”")\(marks) <\(kind.prefix(40))>"
        return ([line] + children.map { $0.text(depth: depth + 1) }).joined(separator: "\n")
    }

    /// Roles a person can act on.
    static let controls: Set<String> = [
        "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXTextField", "AXTextArea", "AXSlider", "AXLink", "AXDisclosureTriangle", "AXComboBox", "AXIncrementor",
    ]
}
