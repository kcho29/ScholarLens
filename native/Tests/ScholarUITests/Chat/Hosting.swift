import AppKit
import SwiftUI
import Testing
@testable import ScholarUI

/// A view in a window that is never shown.
@MainActor
final class Hosted<Content: View> {
    let window: NSWindow
    let host: NSHostingView<AnyView>

    init(_ view: Content, width: CGFloat, height: CGFloat, dark: Bool = false) {
        host = NSHostingView(rootView: AnyView(view))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.sizingOptions = []
        window.contentView = host
        host.layoutSubtreeIfNeeded()
    }

    func settle(_ rounds: Int = 6) async {
        for _ in 0..<rounds {
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(15))
        }
        host.layoutSubtreeIfNeeded()
    }

    func views<V: NSView>(_ type: V.Type) -> [V] {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return all(host).compactMap { $0 as? V }
    }

    /// Writes a picture when SCHOLARLENS_SNAPSHOTS names a folder.
    func snapshot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SCHOLARLENS_SNAPSHOTS"],
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * 2, pixelsHigh: Int(host.bounds.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return }
        bitmap.size = host.bounds.size
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: host.bounds.size).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}

enum Sample {
    static let rich = #"""
    # Attention, briefly

    Scaled dot-product attention compares each **query** with every *key*, then averages the `values`. See [Page 3] and p. 12, or [the paper](https://arxiv.org/abs/1706.03762).

    $$\text{Attention}(Q,K,V) = \text{softmax}\left(\frac{QK^T}{\sqrt{d_k}}\right)V$$

    The factor $\sqrt{d_k}$ matters: for large $d_k$ the products grow, and \(\mathrm{softmax}\) saturates. Training cost about $5 and $10 per run.

    ## Steps

    1. Project the input: $Q = XW^Q$
    2. Score with
       \[ s_{ij} = \frac{q_i \cdot k_j}{\sqrt{d_k}} \]
       which is then normalised.
    3. Combine
       - over positions
         - and heads
       - with ~~no~~ dropout

    - [x] Read the abstract
    - [ ] Check the appendix on page 14

    > The Transformer allows for significantly more parallelization, and can reach a new state of the art after being trained for as little as twelve hours.
    >
    > It holds that $a^2 + b^2 = c^2$.

    | Model | BLEU | Cost ($|x|$) |
    |:--|--:|:-:|
    | ByteNet | 23.75 | $10^{18}$ |
    | Transformer (big) with a rather long name that wraps | **28.4** | $2.3 \cdot 10^{19}$ |

    ### Code

    ```python
    def attention(q, k, v):
        scores = q @ k.transpose(-2, -1) / math.sqrt(k.size(-1))  # a long line that scrolls
        return softmax(scores) @ v
    ```

    ---

    Broken maths falls back: $\notacommand{x}$, and <b>HTML</b> stays text.
    """#
}
