# 2. Native Swift stack, platform floor and distribution

- Status: Accepted
- Date: 2026-12-15

## Context

Solon must feel like part of macOS: appear in under 100 ms, use little memory and near-zero CPU when idle. Most of its work is calling macOS APIs (Accessibility, NSWorkspace, Spotlight, Keychain, Foundation Models). An earlier plan used a Rust core bridged to Swift with UniFFI.

## Decision

- **Swift only.** SwiftUI for views, hosted in an AppKit `NSPanel` for the launcher window. No Rust core, no Electron, no web views, no bundled runtimes. `URLSession` for networking, not third-party HTTP stacks.
- **macOS 26 or later, Apple Silicon (arm64) only.** The on-device Foundation Models framework requires macOS 26, and dropping older systems and Intel removes compatibility code. Features still degrade gracefully when Apple Intelligence is off or unavailable.
- **Project layout:** a thin app target in `apps/macos`, described by XcodeGen (`project.yml`), and all logic in one Swift package, `packages/SolonKit`, split into modules. The generated `.xcodeproj` is not committed, which avoids `project.pbxproj` merge conflicts.
- **Not sandboxed, not on the Mac App Store.** Reading selections in other apps and moving their windows needs Accessibility, which the App Sandbox does not allow. Builds use the hardened runtime.
- **Distribution:** Developer ID signed and notarized builds on GitHub Releases, a Homebrew cask, and Sparkle 2 for updates (issue #5).
- **Bundle identifier:** `com.pragyanfyi.solon`, permanent: macOS ties Accessibility permission and Keychain items to it.

## Consequences

- One language and toolchain; contributors need only Xcode and XcodeGen.
- A future Windows or Linux version would share no code. Accepted: Solon is a Mac app.
- Without the App Store, we own signing, notarization and updates, so the release pipeline must be automated early.
