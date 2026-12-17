// Shared look for the popover: rounded cards, small caps section titles and chips,
// in the style of a Vorssaint-like menu bar panel. Follows the Mac's Light/Dark setting.

import SwiftUI
import AppKit

enum Theme {
    static let accent = Color(red: 1.0, green: 0.45, blue: 0.30)   // Robobuddy's coral
    static let card = Color.primary.opacity(0.06)
    static let cardBorder = Color.primary.opacity(0.08)
    static let chip = Color.primary.opacity(0.09)
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.cardBorder, lineWidth: 1))
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 12, weight: .bold))
            .tracking(0.8)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Chip: View {
    let text: String
    var warn = false
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(warn ? Color.orange.opacity(0.22) : Theme.chip))
            .foregroundStyle(warn ? Color.orange : Color.primary)
    }
}

/// A full-width rounded button for the bottom of the popover (Settings, Quit).
struct PanelButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(hover ? Color.primary.opacity(0.12) : Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Theme.cardBorder, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// A row that highlights when the pointer is over it.
struct HoverRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder var content: Content
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) { content }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(hover ? Color.primary.opacity(0.09) : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Robobuddy's mascot drawn as a one-color shape, for the menu bar (a "template" image,
/// so macOS tints it to match the menu bar).
enum MenuBarIcon {
    static func make() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setFill()
            NSColor.black.setStroke()
            // Antenna and its ball
            let stalk = NSBezierPath()
            stalk.move(to: NSPoint(x: 9, y: 13.2))
            stalk.line(to: NSPoint(x: 9, y: 15.6))
            stalk.lineWidth = 1.4
            stalk.stroke()
            NSBezierPath(ovalIn: NSRect(x: 7.6, y: 15.0, width: 2.8, height: 2.8)).fill()
            // Ears
            NSBezierPath(roundedRect: NSRect(x: 0.6, y: 6.0, width: 2.2, height: 4.2), xRadius: 1, yRadius: 1).fill()
            NSBezierPath(roundedRect: NSRect(x: 15.2, y: 6.0, width: 2.2, height: 4.2), xRadius: 1, yRadius: 1).fill()
            // Head with the face cut out
            let head = NSBezierPath(roundedRect: NSRect(x: 2.6, y: 2.2, width: 12.8, height: 11.4), xRadius: 3.6, yRadius: 3.6)
            let eyeL = NSBezierPath(roundedRect: NSRect(x: 5.4, y: 7.0, width: 2.3, height: 3.0), xRadius: 1.1, yRadius: 1.1)
            let eyeR = NSBezierPath(roundedRect: NSRect(x: 10.3, y: 7.0, width: 2.3, height: 3.0), xRadius: 1.1, yRadius: 1.1)
            let smile = NSBezierPath(roundedRect: NSRect(x: 6.6, y: 4.3, width: 4.8, height: 1.4), xRadius: 0.7, yRadius: 0.7)
            head.append(eyeL); head.append(eyeR); head.append(smile)
            head.windingRule = .evenOdd
            head.fill()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Robobuddy"
        return img
    }
}
