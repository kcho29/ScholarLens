import SwiftUI
import Testing
@testable import ScholarUI

@MainActor @Suite struct ChatSnapshots {
    @Test(arguments: [false, true]) func richMarkdown(dark: Bool) async {
        let view = Hosted(MarkdownView(Sample.rich, pageCount: 15).padding(16), width: 380, height: 1240, dark: dark)
        await view.settle()
        view.snapshot("rich-\(dark ? "dark" : "light")")
        #expect(view.views(ChatTextView.self).count > 4)
    }
}
