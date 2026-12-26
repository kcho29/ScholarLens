# Astryx for Apple platforms

A copy of the Swift package in Meta's Astryx design system. ScholarLens reads its theme values.

- Source: https://github.com/meta/astryx, folder `packages/native/apple`
- Commit: `7b37fda0c14729592368f734158d87dc6187643e`
- License: MIT, in [LICENSE](LICENSE), copied from the root of that repository
- Status: experimental upstream. Names and values can change without notice.

## What differs from the source

- `Sources/` is unmodified. Do not edit it; change `native/Sources/ScholarUI/Design/` instead.
- `Package.swift` has no test targets.
- Left out: `Tests/`, `Templates/`, `README.md`, `.gitignore`. The fonts that the themes name are not included either.

Only files in `native/Sources/ScholarUI/Design/` may import it. It exports its own `Text`, `Button` and `Card`, and SwiftUI
with them, so the names clash anywhere else. A test checks this.

## Update

1. Clone the source and check out the new commit.
2. Replace `Sources/` and `LICENSE` with the new ones. Compare `Package.swift` by hand and leave its test targets out.
3. Write the new commit above.
4. In `native/`, run `swift test` and `scripts/bundle.sh`, then compare pictures of the main screens in light and dark.
